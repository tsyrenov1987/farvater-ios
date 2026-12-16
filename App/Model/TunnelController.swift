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

    /// Traffic is routed.
    var isOn: Bool {
        if case .on = self { return true }
        return false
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
    /// What the extension learned when it refreshed catalogues from their addresses.
    private(set) var refreshed: [CatalogueRefresh] = []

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
            let onDemand = all.first.map { "\($0.isOnDemandEnabled) \($0.onDemandRules?.count ?? 0)" } ?? ""
            DebugLog.write(["ev": "configs", "n": all.count, "on_demand": onDemand])
        #endif
        // One configuration only: extra copies would make iOS juggle profiles. The one carrying a tunnel
        // stays; removing it would stop the tunnel.
        let idle = { (m: NETunnelProviderManager) in [.disconnected, .invalid].contains(m.connection.status) }
        manager = all.first { !idle($0) } ?? all.first
        for extra in all where extra !== manager && idle(extra) { try? await extra.removeFromPreferences() }
        statusChanged()
    }

    /// The configuration as saved now: the Shortcuts actions change it from outside, and iOS refuses to save
    /// a stale copy.
    private func fresh() async -> NETunnelProviderManager? {
        await loading?.value
        guard let m = manager else { return nil }
        try? await m.loadFromPreferences()
        return m
    }

    /// `catalogues` are the ones the core picks paths from; `direct`, the sites it reaches around them; `rules`
    /// are Farvater Pro's auto-connect rules (empty: none). iOS follows them from now on.
    func connect(catalogues: [CatalogueEntry], direct: [String], rules: [NEOnDemandRule]) async {
        #if DEBUG
            DebugLog.write(["t": Self.nowMs, "ev": "connect", "catalogues": catalogues.count, "rules": rules.count])
        #endif
        let current = await fresh()
        // A running tunnel takes a new catalogue by restarting: stop it first. With auto-connect on, iOS would
        // bring the old configuration straight back, so its rules rest until the new one is saved.
        if let m = current, [.connecting, .connected, .reasserting].contains(m.connection.status) {
            userStopped = true
            if m.isOnDemandEnabled {
                m.isOnDemandEnabled = false
                try? await m.saveToPreferences()
            }
            m.connection.stopVPNTunnel()
            for _ in 0..<50 where ![.disconnected, .invalid].contains(m.connection.status) {
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        userStopped = false
        state = .loading
        let m = current ?? NETunnelProviderManager()
        let proto = NETunnelProviderProtocol()
        proto.providerBundleIdentifier = (Bundle.main.bundleIdentifier ?? "app.farvater") + ".tunnel"
        proto.serverAddress = "Farvater"
        proto.providerConfiguration = Self.configuration(catalogues, direct: direct)
        m.protocolConfiguration = proto
        m.localizedDescription = "Farvater One"
        m.isEnabled = true
        m.onDemandRules = rules
        m.isOnDemandEnabled = !rules.isEmpty
        do {
            // The first save asks the person to allow adding a VPN configuration.
            try await m.saveToPreferences()
            try await m.loadFromPreferences()
            manager = m
            sawStart = true
            // With auto-connect on, iOS may already be starting it from the rules.
            if ![.connecting, .connected].contains(m.connection.status) { try m.connection.startVPNTunnel() }
        } catch {
            state = .failed(.permission, detail: error.localizedDescription)
        }
    }

    /// With auto-connect on, iOS would start the tunnel again at once: the rules rest until the next Connect.
    func disconnect() {
        userStopped = true
        state = .off
        Task {
            guard let m = await fresh() else { return }
            if m.isOnDemandEnabled {
                m.isOnDemandEnabled = false
                try? await m.saveToPreferences()
            }
            m.connection.stopVPNTunnel()
        }
    }

    /// The account was deleted: the tunnel stops and its configuration leaves iOS Settings, auto-connect with it.
    func forget() async {
        userStopped = true
        state = .off
        guard let m = await fresh() else { return }
        m.isOnDemandEnabled = false
        m.connection.stopVPNTunnel()
        for _ in 0..<50 where ![.disconnected, .invalid].contains(m.connection.status) {
            try? await Task.sleep(for: .milliseconds(100))
        }
        try? await m.removeFromPreferences()
        manager = nil
    }

    /// The auto-connect rules changed, or Pro went away: saved into the configuration at once, so iOS follows
    /// them with the app closed. Rules paused by Disconnect stay paused until Connect. Before the first
    /// connection there is no configuration; Connect saves them.
    func setOnDemand(_ rules: [NEOnDemandRule]) async {
        guard let m = await fresh() else { return }
        let paused = !m.isOnDemandEnabled && !(m.onDemandRules ?? []).isEmpty
        if rules.isEmpty && (m.onDemandRules ?? []).isEmpty && !m.isOnDemandEnabled { return }
        m.onDemandRules = rules
        m.isOnDemandEnabled = !rules.isEmpty && !paused
        try? await m.saveToPreferences()
    }

    /// Catalogues or direct sites changed while the tunnel is down: with auto-connect on, or from iOS's own VPN
    /// switch, it may start at any moment, so the saved configuration takes them at once.
    func setCatalogues(_ catalogues: [CatalogueEntry], direct: [String]) async {
        guard let m = await fresh(), let proto = m.protocolConfiguration as? NETunnelProviderProtocol else { return }
        let conf = Self.configuration(catalogues, direct: direct)
        if NSDictionary(dictionary: proto.providerConfiguration ?? [:]).isEqual(to: conf) { return }
        proto.providerConfiguration = conf
        m.protocolConfiguration = proto
        try? await m.saveToPreferences()
    }

    private static func configuration(_ catalogues: [CatalogueEntry], direct: [String]) -> [String: Any] {
        [
            TunnelIPC.sourcesKey: catalogues.map(\.source), TunnelIPC.savedListKey: catalogues.map(\.saved),
            TunnelIPC.directKey: direct,
        ]
    }

    /// The whole receipt history from the running core (the journal export); empty when not connected.
    func receipts() async -> [[String: Any]] {
        guard let session = manager?.connection as? NETunnelProviderSession,
            let data = await Self.send(session, TunnelIPC.request(.receipts))
        else { return [] }
        return JSONObject(data: data).raw["receipts"] as? [[String: Any]] ?? []
    }

    /// Has the running tunnel add what it carried up to now to the day's count (`TrafficLog`).
    func noteTraffic() async {
        guard let session = manager?.connection as? NETunnelProviderSession else { return }
        _ = await Self.send(session, TunnelIPC.request(.traffic))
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
            // A new session: how the last one ended is told; how this one ends will be.
            UserDefaults.standard.removeObject(forKey: Self.lostKey)
        case .disconnecting:
            break
        case .disconnected, .invalid:
            stopPolling()
            if userStopped || !sawStart {
                let asked = userStopped
                userStopped = false
                state = .off
                if !asked { Task { await noteLastDisconnect() } }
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
                noteLost(e)
            }
        }
    }

    /// The app comes to a tunnel already down (it was not running when the tunnel went): the error iOS kept, if any,
    /// goes to the journal; the state stays off.
    private func noteLastDisconnect() async {
        guard let connection = manager?.connection else { return }
        do {
            try await connection.fetchLastDisconnectError()
        } catch let e as NSError {
            if e.domain != TunnelIPC.errorDomain { noteLost(e) }
        }
    }

    /// The error iOS kept for a tunnel that went down on its own goes to Orden's journal once (`JournalEvents.lost`):
    /// an extension iOS killed (memory, a crash) sends no `down`, and this is the only word of why. iOS keeps the
    /// error until the next connection and the app reads it at every return, so the same one is noted once.
    private func noteLost(_ e: NSError) {
        #if ORDEN_CODE
            let key = "\(e.domain) \(e.code) \(e.localizedDescription)"
            guard UserDefaults.standard.string(forKey: Self.lostKey) != key else { return }
            UserDefaults.standard.set(key, forKey: Self.lostKey)
            Journal.note(JournalEvents.lost(e))
        #endif
    }

    private static let lostKey = "journal.lost"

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
        let r = o.objects("catalogues").map {
            CatalogueRefresh(source: $0.string("source"), title: $0.string("title"), paths: Int($0.int("paths")), ms: $0.int("refreshed_ms"))
        }
        if !r.isEmpty { refreshed = r }
    }

    #if DEBUG
        /// Debug builds only: has the extension stop its core, to see the watchdog take the tunnel down.
        func killCore() async {
            guard let session = manager?.connection as? NETunnelProviderSession else { return }
            _ = await Self.send(session, TunnelIPC.request(.die))
        }

        /// Debug builds only, for the simulator, where no packet tunnel runs: the core runs in the app itself and its
        /// statuses reach the screen as the extension's would.
        func demo(catalogue text: String) async {
            guard (try? Core.start(text, network: "demo")) != nil else { return }
            state = .proving(attempt: 1, error: "")
            let proof = await Task.detached { Proof(JSONObject(json: Core.proveDelivery(timeoutMs: 20_000))) }.value
            guard proof.ok else {
                state = .failed(.tunnel, detail: "")
                return
            }
            state = .on(proof: proof, sinceMs: Self.nowMs, fromSaved: false)
            while !Task.isCancelled {
                status = CoreStatus(JSONObject(json: Core.screenStatusJSON()))
                try? await Task.sleep(for: .seconds(2))
            }
        }

        private static var nowMs: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
    #endif

    /// Asks the extension; nil when it doesn't answer within three seconds.
    nonisolated static func send(_ session: NETunnelProviderSession, _ message: Data) async -> Data? {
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

/// A catalogue the extension loaded from its address again.
struct CatalogueRefresh: Equatable {
    let source: String
    let title: String
    let paths: Int
    let ms: Int64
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
                "go": o.object("go")?.int("total") ?? 0, "tasks": o.object("go")?.int("tasks") ?? 0,
                "peak_go": o.object("peak_go")?.int("total") ?? 0,
                "paths": st.objects("paths").count, "leader_rail": st.objects("paths").first { $0.bool("leader") }?.string("rail") ?? "",
                // What the widget reads: the extension's phase and how old its heartbeat is, through the shared keychain.
                "widget": WidgetShared.tunnel.map { "\($0.phase) \(Int64(Date().timeIntervalSince1970 * 1000) - $0.checkedMs)ms" } ?? "none",
            ])
        }
    }
#endif
