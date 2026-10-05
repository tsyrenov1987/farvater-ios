import Foundation
import NetworkExtension
import Observation

enum TunnelState: Equatable {
    case off
    /// Fetching the catalogue and starting the switchboard.
    case loading
    /// Waiting for the first delivery proof; `attempt` > 1 after failed proofs, with the last `error`.
    case proving(attempt: Int, error: String)
    /// Traffic is routed; `proof` is what made it so.
    case on(proof: Proof, sinceMs: Int64, fromSaved: Bool)
    case failed(FailReason, detail: String)
    /// iOS reports the tunnel as up, but the extension stopped answering. Never drawn as connected.
    case silent

    var live: Bool {
        switch self {
        case .on, .proving: return true
        default: return false
        }
    }

    var working: Bool {
        switch self {
        case .loading, .proving: return true
        default: return false
        }
    }
}

/// The app's side of the tunnel: the VPN configuration, start and stop, and the extension's reports.
/// "Connected" is drawn only from a fresh report of the extension saying so; iOS's own status alone
/// never makes it.
@MainActor
@Observable
final class TunnelController {
    private(set) var state: TunnelState = .off {
        didSet {
            #if DEBUG
                if state != oldValue { DebugLog.write(["t": Self.nowMs, "app_state": state.debugName]) }
            #endif
        }
    }
    private(set) var status = CoreStatus.empty
    private(set) var progress = Progress.none
    private(set) var coreVersion = ""
    /// The extension's memory now and at its peak (bytes): the budget is about 50 MiB.
    private(set) var footprint: (now: Int64, peak: Int64) = (0, 0)
    /// What the extension learned when it refreshed the catalogue from its address.
    private(set) var refreshed: (title: String, paths: Int, ms: Int64)?

    /// A report older than this, while iOS says the tunnel is up, makes the state `silent`.
    nonisolated static let silenceLimit: TimeInterval = 6

    private var manager: NETunnelProviderManager?
    /// Reading the saved configuration; connecting waits for it, or it would add a second one.
    private var loading: Task<Void, Never>?
    private var poller: Task<Void, Never>?
    private var lastAnswer = Date.distantPast
    /// When the app last asked; a long gap means it was suspended in the background.
    private var lastAsk = Date.distantPast
    private var userStopped = false
    /// Whether this app session saw the tunnel start, so a later stop is worth explaining.
    private var sawStart = false

    init() {
        NotificationCenter.default.addObserver(forName: .NEVPNStatusDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.statusChanged() }
        }
        loading = Task { await load() }
    }

    private func load() async {
        let all = (try? await NETunnelProviderManager.loadAllFromPreferences()) ?? []
        #if DEBUG
            DebugLog.write(["ev": "configs", "n": all.count])
        #endif
        // One configuration only: extra copies would make iOS juggle profiles. The one carrying a tunnel
        // stays; removing it would stop the tunnel.
        let idle = { (m: NETunnelProviderManager) in [.disconnected, .invalid].contains(m.connection.status) }
        manager = all.first { !idle($0) } ?? all.first
        for extra in all where extra !== manager && idle(extra) { try? await extra.removeFromPreferences() }
        statusChanged()
    }

    func connect(source: String, saved: String) async {
        await loading?.value
        // A running tunnel takes a new catalogue by restarting: stop it first.
        if let c = manager?.connection, [.connecting, .connected, .reasserting].contains(c.status) {
            userStopped = true
            c.stopVPNTunnel()
            for _ in 0..<50 where ![.disconnected, .invalid].contains(c.status) {
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        userStopped = false
        state = .loading
        let m = manager ?? NETunnelProviderManager()
        let proto = NETunnelProviderProtocol()
        proto.providerBundleIdentifier = (Bundle.main.bundleIdentifier ?? "app.farvater") + ".tunnel"
        proto.serverAddress = "Farvater"
        proto.providerConfiguration = [TunnelIPC.sourceKey: source, TunnelIPC.savedKey: saved]
        m.protocolConfiguration = proto
        m.localizedDescription = "Farvater"
        m.isEnabled = true
        do {
            // The first save asks the person to allow adding a VPN configuration.
            try await m.saveToPreferences()
            try await m.loadFromPreferences()
            manager = m
            sawStart = true
            try m.connection.startVPNTunnel()
        } catch {
            state = .failed(.permission, detail: error.localizedDescription)
        }
    }

    func disconnect() {
        userStopped = true
        manager?.connection.stopVPNTunnel()
        state = .off
    }

    /// The whole receipt history from the running core (the journal export); empty when not connected.
    func receipts() async -> [[String: Any]] {
        guard let session = manager?.connection as? NETunnelProviderSession,
            let data = await Self.send(session, TunnelIPC.request(.receipts))
        else { return [] }
        return JSONObject(data: data).raw["receipts"] as? [[String: Any]] ?? []
    }

    private func statusChanged() {
        switch manager?.connection.status ?? .invalid {
        case .connecting, .reasserting:
            if !state.working { state = .loading }
            sawStart = true
            startPolling()
        case .connected:
            sawStart = true
            startPolling()
        case .disconnecting:
            break
        case .disconnected, .invalid:
            stopPolling()
            if userStopped || !sawStart {
                userStopped = false
                state = .off
                return
            }
            sawStart = false
            Task { await explainStop() }
        @unknown default:
            break
        }
    }

    /// Why the tunnel went down without being asked to: the extension's own error, read back from iOS.
    private func explainStop() async {
        guard let connection = manager?.connection else { return }
        do {
            try await connection.fetchLastDisconnectError()
            state = .off
        } catch let e as NSError {
            #if DEBUG
                let u = e.userInfo[NSUnderlyingErrorKey] as? NSError
                DebugLog.write([
                    "t": Self.nowMs, "stop_error": "\(e.domain) \(e.code)", "underlying": u.map { "\($0.domain) \($0.code)" } ?? "",
                    "keys": e.userInfo.keys.sorted().joined(separator: ","),
                ])
            #endif
            if e.domain == TunnelIPC.errorDomain {
                state = e.code == TunnelIPC.stoppedCode ? .off : .failed(FailReason(rawValue: e.code) ?? .tunnel, detail: e.localizedDescription)
            } else {
                state = .failed(.tunnel, detail: "")
            }
        }
    }

    private func startPolling() {
        guard poller == nil else { return }
        poller = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                guard let self else { return }
                // During the proof: the byte counter often, the full report now and then.
                let fast = self.state.working
                await self.ask(fast && tick % 8 != 0 ? .progress : .state)
                tick += 1
                try? await Task.sleep(for: .milliseconds(fast ? 250 : 2000))
            }
        }
    }

    private func stopPolling() {
        poller?.cancel()
        poller = nil
        progress = .none
    }

    private func ask(_ op: TunnelIPC.Op) async {
        guard let session = manager?.connection as? NETunnelProviderSession else { return }
        let asked = Date.now
        lastAnswer = Self.quietSince(lastAnswer: lastAnswer, lastAsk: lastAsk, now: asked)
        lastAsk = asked
        if let data = await Self.send(session, TunnelIPC.request(op)) {
            lastAnswer = .now
            apply(JSONObject(data: data), full: op == .state)
        } else if Self.silent(connected: session.status == .connected, lastAnswer: lastAnswer, now: .now) {
            state = .silent
        }
    }

    /// iOS says the tunnel is up, yet the extension hasn't answered for longer than the limit.
    nonisolated static func silent(connected: Bool, lastAnswer: Date, now: Date) -> Bool {
        connected && now.timeIntervalSince(lastAnswer) > silenceLimit
    }

    /// Where silence counts from: the last answer, or now when the app itself hasn't asked for longer than
    /// the limit (suspended in the background), so coming back to it doesn't read as silence.
    nonisolated static func quietSince(lastAnswer: Date, lastAsk: Date, now: Date) -> Date {
        now.timeIntervalSince(lastAsk) > silenceLimit ? max(lastAnswer, now) : lastAnswer
    }

    func apply(_ o: JSONObject, full: Bool) {
        guard !userStopped else { return }
        switch TunnelPhase(rawValue: o.string("phase")) {
        case .loading:
            state = .loading
        case .proving:
            state = .proving(attempt: Int(o.int("attempt", 1)), error: o.string("error"))
            progress = o.object("progress").map(Progress.init) ?? progress
        case .on:
            state = .on(proof: Proof(o.object("proof") ?? JSONObject()), sinceMs: o.int("since_ms"), fromSaved: o.bool("from_saved"))
        case nil:
            break
        }
        guard full else { return }
        #if DEBUG
            DebugLog.append(o)
        #endif
        status = CoreStatus(o.object("status") ?? JSONObject())
        coreVersion = o.string("core")
        footprint = (o.int("footprint"), o.int("peak_footprint"))
        if let c = o.object("catalogue"), c.has("refreshed_ms") {
            refreshed = (c.string("title"), Int(c.int("paths")), c.int("refreshed_ms"))
        }
    }

    #if DEBUG
        /// Debug builds only: has the extension stop its core, to see the watchdog take the tunnel down.
        func killCore() async {
            guard let session = manager?.connection as? NETunnelProviderSession else { return }
            _ = await Self.send(session, TunnelIPC.request(.die))
        }

        private static var nowMs: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
    #endif

    /// Asks the extension; nil when it doesn't answer within three seconds.
    private nonisolated static func send(_ session: NETunnelProviderSession, _ message: Data) async -> Data? {
        await withCheckedContinuation { (cont: CheckedContinuation<Data?, Never>) in
            let once = Once()
            do {
                try session.sendProviderMessage(message) { data in once.run { cont.resume(returning: data) } }
            } catch {
                once.run { cont.resume(returning: nil) }
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) { once.run { cont.resume(returning: nil) } }
        }
    }
}

/// Runs its closure the first time only.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func run(_ body: () -> Void) {
        let first = lock.withLock { () -> Bool in
            defer { done = true }
            return !done
        }
        if first { body() }
    }
}

#if DEBUG
    extension TunnelState {
        /// The case without its proof or error text.
        var debugName: String {
            switch self {
            case .off: "off"
            case .loading: "loading"
            case let .proving(attempt, _): "proving \(attempt)"
            case .on: "on"
            case let .failed(reason, _): "failed \(reason)"
            case .silent: "silent"
            }
        }
    }

    extension DebugLog {
        static func append(_ o: JSONObject) {
            let st = o.object("status") ?? JSONObject()
            write([
                "t": Int64(Date().timeIntervalSince1970 * 1000), "phase": o.string("phase"), "attempt": o.int("attempt"),
                "footprint": o.int("footprint"), "peak": o.int("peak_footprint"), "flows": st.int("flows"),
                "go": o.object("go")?.int("total") ?? 0, "goroutines": o.object("go")?.int("goroutines") ?? 0,
                "peak_go": o.object("peak_go")?.int("total") ?? 0,
                "paths": st.objects("paths").count, "leader_rail": st.objects("paths").first { $0.bool("leader") }?.string("rail") ?? "",
            ])
        }
    }
#endif
