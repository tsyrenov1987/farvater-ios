import Engine
import Network
import NetworkExtension
import WidgetKit

/// Order of bring-up: catalogues → switchboard → delivery proof → tunnel settings → packet loop.
/// Traffic is routed only after the core has proved that data arrives through it; until then the
/// phone's network is left alone (the system shows "Connecting"). The extension's own connections
/// to the paths never enter its tunnel, so nothing needs protecting.
///
/// A watchdog takes the tunnel down when the packet loop or the switchboard stops answering:
/// the phone must never show a VPN as up while nothing carries its traffic.
final class PacketTunnelProvider: NEPacketTunnelProvider {
    /// A footprint this close to the system's limit is written down at once (`Journal.memHigh`), at most once a
    /// minute: if the extension is killed next, the journal still says what it held and what the core was doing.
    private static let memHighFootprint: UInt64 = 42 << 20
    private static let memHighEvery: TimeInterval = 60
    private static let proofTimeoutMs = 15_000
    private static let retryDelays: [TimeInterval] = [2, 5, 10, 20, 30]
    /// Two missed checks in a row (2.5–5 s of silence) take the tunnel down.
    private static let watchdogInterval: TimeInterval = 2.5
    /// How often a live tunnel tells the widget it is still up.
    private static let heartbeat: TimeInterval = 60

    private let lock = NSLock()
    /// What the core's byte counters said at the last look (`noteTraffic`). Guarded by trafficLock.
    private var trafficMeter = TrafficMeter()
    private let trafficLock = NSLock()
    // Guarded by lock.
    private var snapshot: [String: Any] = ["phase": TunnelPhase.loading.rawValue]
    /// The catalogues loaded from their addresses on this start, for the app.
    private var refreshed: [[String: Any]] = []
    private var stopping = false
    private var pendingStart: ((Error?) -> Void)?
    /// The packet loop runs: packets from the phone go into the engine's stack.
    private var looping = false
    private var peakFootprint: UInt64 = 0
    /// The core's memory report taken at that peak.
    private var peakGo: [String: Any] = [:]
    /// The footprint's peak in each minute since the last summary, in KiB, and the minute being sampled.
    private var minutePeaks: [UInt64] = []
    private var minute: (at: Date, peak: UInt64) = (Date(), 0)
    private var memHighAt = Date.distantPast
    /// The phase the widget was last told.
    private var shownPhase = ""

    private var stack: PacketStack?
    private var watchdog: DispatchSourceTimer?
    private let retryWake = DispatchSemaphore(value: 0)
    private let paths = NWPathMonitor()
    private let firstPath = DispatchSemaphore(value: 0)
    /// The network the core was last told (`NetworkKey`). Guarded by lock.
    private var toldNetwork = ""
    /// The catalogues of this start, fetched again while it proves and while traffic is routed (`refreshCatalogues`);
    /// when the next fetch is due, why, whether one runs, and when a network change last pulled one forward. Guarded by lock.
    private var sources: [(source: String, saved: String)] = []
    private var refreshAt = Date.distantFuture
    private var refreshWhy = "timer"
    private var refreshing = false
    /// When they were last asked for, and Orden's refusal in words that a fetch met while the start still tried:
    /// `bringUp` stops with it. Guarded by lock.
    private var askedAt = Date.distantPast
    private var refusal: String?
    private var routed = false
    private var netKickAt = Date.distantPast
    /// The extension's state on disk, for the start after a run iOS killed (`Breath`); `lastBreath`, what that run left.
    private let breath = Breath(dir: PacketTunnelProvider.memoryFile?.deletingLastPathComponent())
    private var lastBreath: [String: Any]?
    #if ORDEN_CODE
        /// Orden's connection journal, when every catalogue is Orden's (`Journal`). Guarded by lock.
        private var journal: Journal?
        private var journalTimer: DispatchSourceTimer?
        /// The count of the days nothing came through (`DayLog`), when every catalogue is Orden's. Used on daysQueue.
        private var dayLog = DayLog()
        private var daySaved = Date.distantPast
        private var dayTimer: DispatchSourceTimer?
        private let daysQueue = DispatchQueue(label: "app.farvater.tunnel.days")
    #endif
    #if DEBUG
        private var pressure: DispatchSourceMemoryPressure?
    #endif

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        let prev = breath.previous()
        lock.withLock {
            pendingStart = completionHandler
            lastBreath = prev
        }
        breath.start { [weak self] in
            guard let self else { return Breath.Sample(phase: "gone", loop: false, routed: false) }
            return self.lock.withLock {
                Breath.Sample(phase: self.snapshot["phase"] as? String ?? "", loop: self.looping, routed: self.routed)
            }
        }
        publish(TunnelPhase.loading.rawValue)
        #if DEBUG
            DebugLog.write(["ev": "start"])
            // What the process prints before it dies is kept in a file.
            if let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
                .appendingPathComponent("stderr.log")
            {
                freopen(url.path, "a", stderr)
                fputs("stderr captured\n", stderr)
                fflush(stderr)
            }
            let p = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: DispatchQueue(label: "app.farvater.tunnel.pressure"))
            p.setEventHandler { DebugLog.write(["ev": "mem_pressure", "critical": p.data.contains(.critical), "fp": fv_footprint()]) }
            p.resume()
            pressure = p
        #endif
        var seen = false
        paths.pathUpdateHandler = { [weak self, firstPath] path in
            if !seen {
                seen = true
                firstPath.signal()
            }
            self?.networkChanged(path)
        }
        paths.start(queue: DispatchQueue(label: "app.farvater.tunnel.path"))
        let conf = (protocolConfiguration as? NETunnelProviderProtocol)?.providerConfiguration ?? [:]
        Thread.detachNewThread { [self] in bringUp(conf) }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        #if DEBUG
            DebugLog.write(["ev": "stop", "reason": reason.rawValue])
        #endif
        lock.withLock { stopping = true }
        retryWake.signal()
        teardown(Self.why(reason))
        finishStart(NSError(domain: TunnelIPC.errorDomain, code: TunnelIPC.stoppedCode))
        completionHandler()
    }

    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)?) {
        let op = TunnelIPC.Op(rawValue: JSONObject(data: messageData).string("op")) ?? .state
        var out: [String: Any]
        switch op {
        case .traffic:
            noteTraffic()
            #if ORDEN_CODE
                daysQueue.sync { if dayTimer != nil { daysLook(save: true) } }
            #endif
            out = [:]
        case .receipts:
            out = ["receipts": JSONObject.array(json: Core.receiptsJSON()).map(\.raw)]
        case .progress:
            out = lock.withLock { snapshot }
            out["progress"] = JSONObject(json: Core.proofProgress()).raw
        case .state:
            sampleFootprint()
            out = lock.withLock {
                var s = snapshot
                s["catalogues"] = refreshed
                s["peak_footprint"] = peakFootprint
                s["peak_go"] = peakGo
                return s
            }
            out["footprint"] = fv_footprint()
            out["go"] = JSONObject(json: Core.memoryJSON()).raw
            out["core"] = Core.version
            // The app's screens ask every 2 s: the light status carries what they draw, with fewer receipts than the
            // journal's full one.
            if Core.running { out["status"] = JSONObject(json: Core.screenStatusJSON()).raw }
            if out["phase"] as? String == TunnelPhase.proving.rawValue {
                out["progress"] = JSONObject(json: Core.proofProgress()).raw
            }
        #if DEBUG
            case .die:
                DebugLog.write(["ev": "die", "fp": fv_footprint()])
                Core.stop()
                DebugLog.write(["ev": "die_done", "fp": fv_footprint()])
                // What the process does in the seconds after: a jump in memory would mean a jetsam kill.
                Thread.detachNewThread {
                    for _ in 0..<100 {
                        DebugLog.write(["ev": "fp", "fp": fv_footprint(), "go": JSONObject(json: Core.memoryJSON()).int("total")])
                        Thread.sleep(forTimeInterval: 0.1)
                    }
                }
                out = [:]
        #endif
        }
        completionHandler?(try? JSONSerialization.data(withJSONObject: out))
    }

    #if DEBUG
        override func sleep(completionHandler: @escaping () -> Void) {
            DebugLog.write(["ev": "sleep"])
            completionHandler()
        }

        /// Flows the phone slept through must not count against their paths: the journal says how many were set aside.
        override func wake() {
            DebugLog.write(["ev": "wake", "drop_sleep": Self.journalCount("drop_sleep")])
            DispatchQueue.global().asyncAfter(deadline: .now() + 30) {
                DebugLog.write(["ev": "wake+30s", "drop_sleep": Self.journalCount("drop_sleep")])
            }
        }

        private static func journalCount(_ act: String) -> Int {
            JSONObject.array(json: Core.journalJSON()).filter { $0.string("Act") == act }.count
        }
    #endif

    // MARK: Bring-up

    private var isStopping: Bool { lock.withLock { stopping } }

    private func set(_ s: [String: Any]) {
        lock.withLock { snapshot = s }
        publish(s["phase"] as? String ?? "", sinceMs: s["since_ms"] as? Int64 ?? 0)
    }

    /// The widget's copy of the phase (see `WidgetShared`); it is redrawn on every change of phase. Once
    /// stopping, only "off": a bring-up step finishing late must not outlive the stop on the Home Screen.
    private func publish(_ phase: String, sinceMs: Int64 = 0) {
        let changed = lock.withLock { () -> Bool in
            guard shownPhase != phase, phase == "off" || !stopping else { return false }
            shownPhase = phase
            return true
        }
        guard changed else { return }
        WidgetShared.tunnel = WidgetShared.Tunnel(phase: phase, sinceMs: sinceMs, checkedMs: Self.nowMs)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetShared.kind)
    }

    private func bringUp(_ conf: [String: Any]) {
        let catalogues = TunnelIPC.catalogues(conf)
        guard !catalogues.isEmpty else { return fail(.noCatalogue) }
        journalStart(catalogues.map(\.source))
        CoreDevice.set()
        let fetched = Self.fetchAll(catalogues.map(\.source))
        if isStopping { return }
        // A catalogue that can't be had, neither from its address nor saved, is left out: the others still carry.
        var texts: [String] = []
        var fromSaved = false
        var catalogueError = ""
        var loaded: [[String: Any]] = []
        var providers: [String] = []
        var missed = false
        for (i, c) in catalogues.enumerated() {
            guard let f = fetched[i] else {
                texts.append(c.source)
                continue
            }
            if f.ok {
                texts.append(f.text)
                CatalogueCache.save(f.text, for: c.source)
                loaded.append(["source": c.source, "title": f.title, "paths": f.paths, "refreshed_ms": Self.nowMs, "provider": f.provider])
                providers.append(f.provider)
            } else if let saved = Self.savedCopy(c, f) {
                texts.append(saved)
                fromSaved = true
                missed = true
            } else {
                catalogueError = f.error
                missed = true
            }
        }
        CatalogueCache.keep(catalogues.map(\.source))
        // A catalogue that did not load is tried again soon; the others when their provider asks.
        let firstRefresh = missed ? CatalogueSchedule.retry : CatalogueSchedule.every(providers)
        lock.withLock {
            refreshed = loaded
            sources = catalogues
            askedAt = Date()
            refreshAt = Date().addingTimeInterval(firstRefresh)
        }
        guard !texts.isEmpty else { return fail(.catalogue, catalogueError) }
        var text = texts[0]
        if texts.count > 1 {
            let merged = JSONObject(json: Core.mergeCatalogues(Self.jsonArray(texts)))
            guard merged.bool("ok") else { return fail(.catalogue, merged.string("error")) }
            text = merged.string("text")
        }

        _ = firstPath.wait(timeout: .now() + 1)
        Core.setMemoryFile(Self.memoryFile)
        Core.setDirect(conf[TunnelIPC.directKey] as? [String] ?? [])
        let net = network(paths.currentPath) ?? ""
        do {
            try Core.start(text, network: net)
        } catch {
            return fail(.catalogue, Core.describe(error))
        }
        lock.withLock { toldNetwork = net }
        journalNetwork(net)
        daysStart(catalogues.map(\.source))
        // The phone may have moved while the core was starting.
        networkChanged(paths.currentPath)

        var attempt = 1
        var lastError = ""
        while !isStopping {
            // A code Orden turned down since the start: the servers refuse the same key, so no attempt can succeed.
            if let refusal = lock.withLock({ refusal }) { return fail(.catalogue, refusal) }
            set(["phase": TunnelPhase.proving.rawValue, "attempt": attempt, "error": lastError])
            let proof = JSONObject(json: Core.proveDelivery(timeoutMs: Self.proofTimeoutMs))
            if isStopping { return }
            journalProof(proof, attempt: attempt)
            if proof.bool("ok") { return route(proof, fromSaved: fromSaved && !allRefreshed) }
            lastError = proof.string("error")
            set(["phase": TunnelPhase.proving.rawValue, "attempt": attempt, "error": lastError])
            refreshIfDue()
            _ = retryWake.wait(timeout: .now() + Self.retryDelays[min(attempt, Self.retryDelays.count) - 1])
            attempt += 1
        }
    }

    /// Every catalogue address at once: one that doesn't answer then costs its timeout once, not once per
    /// catalogue. nil for a catalogue given as text.
    /// The saved copy of `c`'s catalogue, when the failure `f` leaves it of use. Orden's refusal of the code in words
    /// (its term is over, revoked, a limit) does not: the servers refuse the same key, and the person is told why
    /// instead of a tunnel that connects to nothing and retries all week.
    private static func savedCopy(_ c: (source: String, saved: String), _ f: Fetched) -> String? {
        #if ORDEN_CODE
        if OrdenMirror.refused(c.source, f.error) { return nil }
        #endif
        return CatalogueCache.load(for: c.source) ?? (c.saved.isEmpty ? nil : c.saved)
    }

    private static func fetchAll(_ sources: [String]) -> [Fetched?] {
        final class Results: @unchecked Sendable {
            let lock = NSLock()
            var items: [Fetched?]
            init(_ n: Int) { items = Array(repeating: nil, count: n) }
        }
        let results = Results(sources.count)
        DispatchQueue.concurrentPerform(iterations: sources.count) { i in
            guard sources[i].isURL else { return }
            #if ORDEN_CODE
            // A saved Orden link: the mirror first, and Orden's signed doors when every one is cut.
            let f = OrdenMirror.walk(sources[i], ok: { (f: Fetched) in f.ok }, stop: { OrdenMirror.refused(sources[i], $0.error) }, doors: SignedDoors.fetch) {
                Fetched(JSONObject(json: Core.fetchCatalogue($0)))
            }
            #else
            let f = Fetched(JSONObject(json: Core.fetchCatalogue(sources[i])))
            #endif
            results.lock.withLock { results.items[i] = f }
        }
        return results.items
    }

    private static func jsonArray(_ strings: [String]) -> String {
        (try? JSONSerialization.data(withJSONObject: strings)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }

    private func route(_ proof: JSONObject, fromSaved: Bool) {
        let done = DispatchSemaphore(value: 0)
        var settingsError: Error?
        setTunnelNetworkSettings(Self.networkSettings()) { error in
            settingsError = error
            done.signal()
        }
        done.wait()
        if isStopping { return }
        if let settingsError { return fail(.establish, settingsError.localizedDescription) }
        guard startLoop() else { return fail(.tunnel) }
        set([
            "phase": TunnelPhase.on.rawValue, "proof": proof.raw, "since_ms": Self.nowMs, "from_saved": fromSaved,
        ])
        finishStart(nil)
        lock.withLock { routed = true }
        startWatchdog()
        journalRouted()
        #if DEBUG
            watchForSweep()
        #endif
    }

    #if DEBUG
        /// Debug builds only: a file `sweep` put in Documents (devicectl copy to) runs Core.sweepRails once.
        private func watchForSweep() {
            guard let flag = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
                .appendingPathComponent("sweep")
            else { return }
            Task.detached { [weak self] in
                while let self, !self.isStopping {
                    if FileManager.default.fileExists(atPath: flag.path) {
                        try? FileManager.default.removeItem(at: flag)
                        DebugLog.write(["ev": "sweep_start"])
                        await Core.sweepRails { DebugLog.write($0) }
                    }
                    try? await Task.sleep(nanoseconds: 10_000_000_000)
                }
            }
        }
    #endif

    private static func networkSettings() -> NEPacketTunnelNetworkSettings {
        let s = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
        let v4 = NEIPv4Settings(addresses: [TunConfig.tunV4], subnetMasks: ["255.255.255.255"])
        v4.includedRoutes = [NEIPv4Route.default()]
        s.ipv4Settings = v4
        let v6 = NEIPv6Settings(addresses: [TunConfig.tunV6], networkPrefixLengths: [128])
        v6.includedRoutes = [NEIPv6Route.default()]
        s.ipv6Settings = v6
        let dns = NEDNSSettings(servers: [TunConfig.dns])
        dns.matchDomains = [""]
        s.dnsSettings = dns
        s.mtu = NSNumber(value: TunConfig.mtu)
        return s
    }

    /// Joins the tunnel's packets to the engine's stack: what the phone sends goes in, what the stack answers goes
    /// back. False when the core is not running.
    private func startLoop() -> Bool {
        let flow = packetFlow
        guard let stack = Core.attach(mtu: TunConfig.mtu, output: { packets in
            flow.writePackets(packets, withProtocols: packets.map(Self.family))
        }) else { return false }
        lock.withLock {
            looping = true
            self.stack = stack
        }
        readPackets(into: stack)
        return true
    }

    private func readPackets(into stack: PacketStack) {
        packetFlow.readPackets { [weak self] packets, _ in
            guard let self, self.lock.withLock({ self.looping && self.stack === stack }) else { return }
            stack.input(packets)
            self.readPackets(into: stack)
        }
    }

    /// The protocol number utun wants with each packet, from its version nibble.
    private static func family(_ packet: Data) -> NSNumber {
        NSNumber(value: (packet.first ?? 0) >> 4 == 6 ? AF_INET6 : AF_INET)
    }

    // MARK: Catalogues after the start

    /// Whether every catalogue given by an address has been had from it since the start.
    private var allRefreshed: Bool {
        lock.withLock {
            let fresh = Set(refreshed.compactMap { $0["source"] as? String })
            return sources.allSatisfy { !$0.source.isURL || fresh.contains($0.source) }
        }
    }

    /// From the watchdog, which runs on the wall clock and so also catches up after a sleep, and after each failed
    /// proof of the start: starts a fetch when due.
    private func refreshIfDue() {
        let why = lock.withLock { () -> String? in
            let due = routed ? refreshAt : CatalogueSchedule.whileProving(due: refreshAt, asked: askedAt)
            guard !refreshing, !stopping, Date() >= due else { return nil }
            refreshing = true
            return routed ? refreshWhy : "proving"
        }
        guard let why else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in self?.refreshCatalogues(why) }
    }

    /// Fetches the catalogues again and hands the running core what changed (`Core.reload`): a server that moved to
    /// another address is reached at the new one with no reconnect, and flows open now finish where they are. The
    /// extension's own connections bypass its tunnel, so the fetch goes out as it did at the start.
    private func refreshCatalogues(_ why: String) {
        var after = CatalogueSchedule.retry
        defer {
            lock.withLock {
                refreshing = false
                askedAt = Date()
                refreshAt = after.isFinite ? Date().addingTimeInterval(after) : .distantFuture
                refreshWhy = "timer"
            }
        }
        let catalogues = lock.withLock { sources }
        guard catalogues.contains(where: { $0.source.isURL }) else {
            after = .infinity
            return
        }
        let fetched = Self.fetchAll(catalogues.map(\.source))
        guard !isStopping, Core.running else { return }
        #if ORDEN_CODE
            // The start is still trying, and Orden turned down every code it has: `bringUp` ends it and says why. A tunnel
            // that carries traffic is left alone.
            if let r = OrdenMirror.refusal(zip(catalogues, fetched).map { ($0.source, $1.map { $0.ok ? "" : $0.error } ?? "") }) {
                let proving = lock.withLock { () -> Bool in
                    if !routed { refusal = r }
                    return !routed
                }
                if proving {
                    retryWake.signal()
                    return
                }
            }
        #endif
        var texts: [String] = []
        var loaded: [[String: Any]] = []
        var providers: [String] = []
        var missed = false
        for (i, c) in catalogues.enumerated() {
            guard let f = fetched[i] else {
                texts.append(c.source)
                continue
            }
            if f.ok {
                texts.append(f.text)
                CatalogueCache.save(f.text, for: c.source)
                loaded.append(["source": c.source, "title": f.title, "paths": f.paths, "refreshed_ms": Self.nowMs, "provider": f.provider])
                providers.append(f.provider)
            } else {
                missed = true
                // As at the start, a refused code's saved copy is not tried; one that already carries traffic is kept.
                let kept = lock.withLock { routed } ? CatalogueCache.load(for: c.source) ?? (c.saved.isEmpty ? nil : c.saved) : Self.savedCopy(c, f)
                if let kept { texts.append(kept) }
            }
        }
        // Nothing new came: the core keeps what it runs.
        guard !loaded.isEmpty, !texts.isEmpty else { return }
        lock.withLock {
            let fresh = Set(loaded.compactMap { $0["source"] as? String })
            refreshed = refreshed.filter { !fresh.contains($0["source"] as? String ?? "") } + loaded
        }
        var text = texts[0]
        if texts.count > 1 {
            let merged = JSONObject(json: Core.mergeCatalogues(Self.jsonArray(texts)))
            guard merged.bool("ok") else { return journalCatalogue(why, paths: 0, err: merged.string("error")) }
            text = merged.string("text")
        }
        let r = JSONObject(json: Core.reload(text))
        #if DEBUG
            DebugLog.write(["ev": "catalogue", "why": why, "ok": r.bool("ok"), "changed": r.bool("changed"), "paths": r.int("paths"), "err": r.string("error")])
        #endif
        if r.bool("changed") || !r.bool("ok") { journalCatalogue(why, paths: Int(r.int("paths")), err: r.string("error")) }
        // A start still proving tries the new routes at once instead of waiting out its pause.
        if r.bool("changed") && !lock.withLock({ routed }) { retryWake.signal() }
        // A network that lets only allow-listed sites through takes it later; any other refusal waits for the next catalogue.
        if !r.bool("ok") && CatalogueSchedule.later(r.string("error")) { return }
        after = missed ? CatalogueSchedule.retry : CatalogueSchedule.every(providers)
    }

    // MARK: Watchdog and teardown

    private func startWatchdog() {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "app.farvater.tunnel.watchdog"))
        var misses = 0
        var beat = Date()
        var counted = Date()
        // Leeway lets iOS fold the tick into other wakeups instead of waking the CPU on its own.
        timer.schedule(deadline: .now() + Self.watchdogInterval, repeating: Self.watchdogInterval, leeway: .milliseconds(500))
        timer.setEventHandler { [weak self] in
            guard let self, !self.isStopping else { return }
            self.sampleFootprint()
            let loop = self.lock.withLock { self.looping }
            let core = Core.running
            let alive = loop && core
            #if DEBUG
                var line: [String: Any] = ["ev": "tick", "fp": fv_footprint()]
                if !alive { line.merge(["loop": loop, "core": core]) { $1 } }
                DebugLog.write(line)
            #endif
            misses = alive ? 0 : misses + 1
            if alive { self.refreshIfDue() }
            if alive && Date().timeIntervalSince(counted) >= Self.heartbeat {
                counted = Date()
                self.noteTraffic()
            }
            let quiet = Date().timeIntervalSince(beat)
            if alive && quiet >= Self.heartbeat, var t = WidgetShared.tunnel {
                beat = Date()
                t.checkedMs = Self.nowMs
                WidgetShared.tunnel = t
                // After a long sleep the widget has stopped vouching; it needn't wait for its next look.
                if quiet > WidgetShared.freshFor { WidgetCenter.shared.reloadTimelines(ofKind: WidgetShared.kind) }
            }
            if misses >= 2 {
                self.lock.withLock { self.stopping = true }
                self.teardown("watchdog")
                self.cancelTunnelWithError(Self.error(.coreDied, "watchdog: loop \(loop), core \(core)"))
            }
        }
        watchdog = timer
        timer.resume()
    }

    /// Adds what the core carried since the last look to the day's count (`TrafficLog`): once a minute, when the app
    /// asks, and as the tunnel goes down.
    private func noteTraffic() {
        guard Core.running else { return }
        let paths = CoreStatus(JSONObject(json: Core.screenStatusJSON())).paths
        trafficLock.withLock {
            let d = trafficMeter.since(up: paths.reduce(0) { $0 + $1.upBytes }, down: paths.reduce(0) { $0 + $1.downBytes })
            guard d.up + d.down > 0 else { return }
            var log = TrafficLog(json: WidgetShared.traffic)
            log.add(day: TrafficLog.today(), up: d.up, down: d.down)
            WidgetShared.traffic = log.json
        }
    }

    /// Stops the packet loop, then the switchboard (which also ends a delivery proof in flight), for `why`. Safe to repeat.
    private func teardown(_ why: String) {
        breath.stop(why)
        noteTraffic()
        daysStop()
        journalDown(why)
        watchdog?.cancel()
        watchdog = nil
        publish("off")
        lock.withLock {
            looping = false
            stack = nil
        }
        Core.stop()
    }

    private func fail(_ reason: FailReason, _ detail: String = "") {
        journalProblem("\(reason) \(detail)")
        teardown("\(reason)")
        finishStart(Self.error(reason, detail))
    }

    /// Completes startTunnel exactly once.
    private func finishStart(_ error: Error?) {
        let done = lock.withLock { () -> ((Error?) -> Void)? in
            defer { pendingStart = nil }
            return pendingStart
        }
        done?(error)
    }

    private func sampleFootprint(journal: Bool = true) {
        let now = fv_footprint()
        let high = lock.withLock { () -> Bool in
            if Date().timeIntervalSince(minute.at) >= 60 {
                minutePeaks = Array((minutePeaks + [minute.peak]).suffix(32))
                minute = (Date(), 0)
            }
            minute.peak = max(minute.peak, now / 1024)
            guard journal, now >= Self.memHighFootprint, Date().timeIntervalSince(memHighAt) >= Self.memHighEvery else { return false }
            memHighAt = Date()
            return true
        }
        if high { journalMemHigh(now) }
        guard now > lock.withLock({ peakFootprint }) else { return }
        let go = JSONObject(json: Core.memoryJSON()).raw
        lock.withLock {
            if now > peakFootprint {
                peakFootprint = now
                peakGo = go
            }
        }
    }

    /// The extension's memory for the journal's summaries (`JournalEvents.sum`'s `mem`), in KiB.
    /// Since the last summary: `pm`, the footprint's peak in each minute (MiB), and the core's parts now (`heap`,
    /// `stacks`, `gr` tasks, `valve` times it collected at the edge), so a peak can be told apart.
    private func memSnapshot() -> [String: Any] {
        // Called under the journal's lock: no memhi from here, it would take that lock again.
        sampleFootprint(journal: false)
        let go = JSONObject(json: Core.memoryJSON())
        let (peak, peakGo, minutes) = lock.withLock { () -> (UInt64, [String: Any], [UInt64]) in
            defer { minutePeaks = [] }
            return (peakFootprint, peakGo, minutePeaks + [minute.peak])
        }
        var out = Self.goParts(go)
        out.merge([
            "fp": Int64(fv_footprint() / 1024), "peak": Int64(peak / 1024),
            "peak_go": ((peakGo["total"] as? NSNumber)?.int64Value ?? 0) / 1024,
            "pm": minutes.suffix(32).map { Int64($0 >> 10) },
        ]) { $1 }
        return out
    }

    /// The core's memory report (`Core.memoryJSON`) as the journal's `mem` keys, in KiB.
    private static func goParts(_ go: JSONObject) -> [String: Any] {
        ["go": go.int("total") / 1024, "heap": go.int("heap") / 1024, "stacks": go.int("stacks") / 1024,
         "gr": go.int("tasks"), "valve": go.int("valve")]
    }

    /// The network the core files its evidence under: paths behave differently on each Wi-Fi and on mobile.
    private func network(_ path: Network.NWPath) -> String? {
        guard path.status == .satisfied else { return nil }
        let gateways = path.gateways.compactMap { e -> String? in
            if case let .hostPort(host, _) = e { return "\(host)" }
            return nil
        }
        return NetworkKey.of(
            wifi: path.usesInterfaceType(.wifi), cellular: path.usesInterfaceType(.cellular),
            wired: path.usesInterfaceType(.wiredEthernet), gateways: gateways)
    }

    /// Tells a running core that the phone moved to another network: it resumes what it learned there, with
    /// no restart of the tunnel.
    private func networkChanged(_ path: Network.NWPath) {
        guard Core.running else { return }
        let next = lock.withLock { () -> String? in
            guard let key = NetworkKey.change(from: toldNetwork, to: network(path)) else { return nil }
            toldNetwork = key
            return key
        }
        guard let next else { return }
        Core.setNetwork(next)
        journalNetwork(next)
        // A server that moved while the phone was on the old network may be closed from this one: fetch soon.
        lock.withLock {
            guard routed, Date().timeIntervalSince(netKickAt) >= CatalogueSchedule.netGap else { return }
            netKickAt = Date()
            refreshAt = min(refreshAt, Date().addingTimeInterval(CatalogueSchedule.settle))
            refreshWhy = "net"
        }
        #if DEBUG
            DebugLog.write(["ev": "network", "to": next, "leader": JSONObject(json: Core.screenStatusJSON()).string("leader")])
        #endif
    }

    /// What the core learned per network, kept between sessions in the extension's own container and out of
    /// backups, like the catalogues.
    private static var memoryFile: URL? {
        guard var dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("core", isDirectory: true)
        else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
        return dir.appendingPathComponent("brain-memory.json")
    }

    private static var nowMs: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    /// The error the app reads back with fetchLastDisconnectError. The detail is for classifying only:
    /// it can carry the catalogue address, so the app never shows it as is.
    static func error(_ reason: FailReason, _ detail: String) -> NSError {
        NSError(domain: TunnelIPC.errorDomain, code: reason.rawValue, userInfo: [NSLocalizedDescriptionKey: detail])
    }
}

// MARK: Orden's journal

/// The hooks the bring-up, the watchdog and teardown call; without ORDEN_CODE (the App Store build) they do nothing.
extension PacketTunnelProvider {
    private func journalStart(_ sources: [String]) {
        #if ORDEN_CODE
            let j = Journal.of(sources)
            lock.withLock { journal = j }
            j?.panicked(lock.withLock { lastBreath }.map(Breath.died))
        #endif
    }

    private func journalNetwork(_ key: String) {
        #if ORDEN_CODE
            lock.withLock { journal }?.network(key)
        #endif
    }

    /// A delivery proof ended; one that failed is a moment to send what waits, the tunnel not being in the way yet.
    private func journalProof(_ proof: JSONObject, attempt: Int) {
        #if ORDEN_CODE
            guard let j = lock.withLock({ journal }) else { return }
            let p = Proof(proof)
            j.proof(p, attempt: attempt)
            if !p.ok && j.due { Thread.detachNewThread { j.send() } }
        #endif
    }

    /// Traffic is routed: the journal is sent now, then looks at the core every `Journal.tick` and sends every few minutes.
    private func journalRouted() {
        #if ORDEN_CODE
            guard let j = lock.withLock({ journal }) else { return }
            Thread.detachNewThread { j.send() }
            let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "app.farvater.tunnel.journal"))
            timer.schedule(deadline: .now() + Journal.tick, repeating: Journal.tick, leeway: .seconds(3))
            timer.setEventHandler { [weak self] in
                guard let self, !self.isStopping, Core.running else { return }
                j.look(
                    CoreStatus(JSONObject(json: Core.statusJSON())), coreJournal: { Core.journalJSON() },
                    mem: { self.memSnapshot() }, footprint: { Int64(fv_footprint() / 1024) })
                if j.due { Thread.detachNewThread { j.send() } }
            }
            lock.withLock { journalTimer = timer }
            timer.resume()
        #endif
    }

    /// The footprint reached `memHighFootprint` (`fp`, bytes): what the core holds and does goes down at once.
    private func journalMemHigh(_ fp: UInt64) {
        #if ORDEN_CODE
            guard let j = lock.withLock({ journal }), Core.running else { return }
            var mem = Self.goParts(JSONObject(json: Core.memoryJSON()))
            mem["fp"] = Int64(fp / 1024)
            j.memHigh(mem, CoreStatus(JSONObject(json: Core.statusJSON())))
        #endif
    }

    private func journalCatalogue(_ why: String, paths: Int, err: String) {
        #if ORDEN_CODE
            lock.withLock { journal }?.catalogue(why: why, paths: paths, err: err)
        #endif
    }

    private func journalProblem(_ err: String) {
        #if ORDEN_CODE
            lock.withLock { journal }?.problem(err.trimmingCharacters(in: .whitespaces))
        #endif
    }

    /// The tunnel is going down: the journal takes the core's last state, before the core stops, and is sent.
    private func journalDown(_ why: String) {
        #if ORDEN_CODE
            let (j, timer) = lock.withLock { () -> (Journal?, DispatchSourceTimer?) in
                defer {
                    journal = nil
                    journalTimer = nil
                }
                return (journal, journalTimer)
            }
            timer?.cancel()
            guard let j else { return }
            j.down(why, Core.running ? CoreStatus(JSONObject(json: Core.statusJSON())) : nil, mem: memSnapshot())
            // Sent before the caller goes on: once stopTunnel completes, iOS may end the process at once, and a send
            // left to its own thread would wait for the next start. Bounded, as iOS gives a stop a few seconds.
            let sent = DispatchSemaphore(value: 0)
            Thread.detachNewThread {
                j.send()
                sent.signal()
            }
            _ = sent.wait(timeout: .now() + 3)
        #endif
    }

    /// Looks at the core once a minute from its start on, while it is still proving too: a VPN that cannot come up is
    /// silent as well.
    private func daysStart(_ sources: [String]) {
        #if ORDEN_CODE
            guard let auth = JournalEvents.auth(sources) else { return }
            daysQueue.sync {
                guard !isStopping else { return }
                _ = DayCredit.kept(for: auth.value)
                dayLog = DayLog(json: WidgetShared.days)
                let timer = DispatchSource.makeTimerSource(queue: daysQueue)
                timer.schedule(deadline: .now(), repeating: DayLog.every, leeway: .seconds(5))
                timer.setEventHandler { [weak self] in
                    guard let self, !self.isStopping else { return }
                    self.daysLook()
                    guard self.dayLog.days.values.contains(where: { $0.quietMinutes >= DayLog.credit }) else { return }
                    Task.detached { await DayCredit.sync(sources) }
                }
                dayTimer = timer
                timer.resume()
            }
        #endif
    }

    private func daysStop() {
        #if ORDEN_CODE
            daysQueue.sync {
                guard let timer = dayTimer else { return }
                timer.cancel()
                dayTimer = nil
                daysLook(save: true)
            }
        #endif
    }

    #if ORDEN_CODE
        /// On daysQueue. A day that goes well is written down every five minutes, a silence at every look, and either
        /// when the app asks.
        private func daysLook(save: Bool = false) {
            guard let look = Core.look() else { return }
            let watched = dayLog.watching
            dayLog.look(look)
            guard save || watched || dayLog.watching || look.at.timeIntervalSince(daySaved) >= 300 else { return }
            daySaved = look.at
            WidgetShared.days = dayLog.json
        }
    #endif

    /// Why iOS stopped the tunnel, in the journal's words.
    private static func why(_ reason: NEProviderStopReason) -> String {
        switch reason {
        case .userInitiated: "user"
        case .noNetworkAvailable: "no_network"
        case .unrecoverableNetworkChange: "network_change"
        case .superceded: "superseded"
        case .sleep: "sleep"
        case .appUpdate: "app_update"
        case .configurationDisabled, .configurationRemoved: "config"
        default: "stop \(reason.rawValue)"
        }
    }
}

/// The last copy of each catalogue that loaded from its address, kept in the extension's own container: when
/// an address doesn't answer, the tunnel starts from it. Excluded from backups (it carries the links' secrets).
enum CatalogueCache {
    private static var file: URL? {
        guard let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("catalogue.json")
    }

    /// Source → text, the source as Orden's own link: builds before 117 kept a door's address. Version 0.1.0 (1) kept
    /// one: {"source", "text"}.
    private static func read() -> [String: String] {
        guard let url = file, let data = try? Data(contentsOf: url) else { return [:] }
        let o = JSONObject(data: data)
        if let all = o.raw["catalogues"] as? [String: String] {
            return Dictionary(all.map { (OrdenMirror.canonical($0.key), $0.value) }) { first, _ in first }
        }
        return o.string("source").isEmpty || o.string("text").isEmpty ? [:] : [OrdenMirror.canonical(o.string("source")): o.string("text")]
    }

    private static func write(_ all: [String: String]) {
        guard var url = file, let data = try? JSONSerialization.data(withJSONObject: ["catalogues": all]) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    static func save(_ text: String, for source: String) {
        var all = read()
        all[OrdenMirror.canonical(source)] = text
        write(all)
    }

    /// The saved copy of this source, if any.
    static func load(for source: String) -> String? {
        read()[OrdenMirror.canonical(source)].flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Forgets catalogues the person no longer has.
    static func keep(_ sources: [String]) {
        let all = read()
        let known = Set(sources.map(OrdenMirror.canonical))
        let kept = all.filter { known.contains($0.key) }
        if kept.count != all.count { write(kept) }
    }
}
