import FarvaterCore
import HevSocks5Tunnel
import Network
import NetworkExtension

/// Order of bring-up: catalogue → switchboard → delivery proof → tunnel settings → packet loop.
/// Traffic is routed only after the core has proved that data arrives through it; until then the
/// phone's network is left alone (the system shows "Connecting"). The extension's own connections
/// to the paths never enter its tunnel, so nothing needs protecting.
///
/// A watchdog takes the tunnel down when the packet loop or the switchboard stops answering:
/// the phone must never show a VPN as up while nothing carries its traffic.
final class PacketTunnelProvider: NEPacketTunnelProvider {
    /// The Go runtime's share of the extension's ~50 MiB; hev, Swift and the system take the rest.
    private static let goMemoryLimit: Int64 = 28 << 20
    private static let proofTimeoutMs = 15_000
    private static let retryDelays: [TimeInterval] = [2, 5, 10, 20, 30]
    /// Two missed checks in a row (2.5–5 s of silence) take the tunnel down.
    private static let watchdogInterval: TimeInterval = 2.5

    private let lock = NSLock()
    // Guarded by lock.
    private var snapshot: [String: Any] = ["phase": TunnelPhase.loading.rawValue]
    private var catalogue: [String: Any] = [:]
    private var stopping = false
    private var pendingStart: ((Error?) -> Void)?
    private var hevRunning = false
    private var peakFootprint: UInt64 = 0
    /// The Go runtime's memory report taken at that peak: how much of it was the core's.
    private var peakGo: [String: Any] = [:]

    private var socksPort = 0
    private var hevThread: Thread?
    private var watchdog: DispatchSourceTimer?
    private let retryWake = DispatchSemaphore(value: 0)
    private let paths = NWPathMonitor()
    private let firstPath = DispatchSemaphore(value: 0)
    #if DEBUG
        private var pressure: DispatchSourceMemoryPressure?
    #endif

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        lock.withLock { pendingStart = completionHandler }
        #if DEBUG
            DebugLog.write(["ev": "start"])
            // A Go panic prints its trace to stderr and exits with no crash report: keep stderr in a file.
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
        paths.pathUpdateHandler = { [firstPath] _ in
            if !seen {
                seen = true
                firstPath.signal()
            }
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
        teardown()
        finishStart(NSError(domain: TunnelIPC.errorDomain, code: TunnelIPC.stoppedCode))
        completionHandler()
    }

    override func handleAppMessage(_ messageData: Data, completionHandler: ((Data?) -> Void)?) {
        let op = TunnelIPC.Op(rawValue: JSONObject(data: messageData).string("op")) ?? .state
        var out: [String: Any]
        switch op {
        case .receipts:
            out = ["receipts": JSONObject.array(json: MobileReceiptsJSON()).map(\.raw)]
        case .progress:
            out = lock.withLock { snapshot }
            out["progress"] = JSONObject(json: MobileProofProgress()).raw
        case .state:
            sampleFootprint()
            out = lock.withLock {
                var s = snapshot
                s["catalogue"] = catalogue
                s["peak_footprint"] = peakFootprint
                s["peak_go"] = peakGo
                return s
            }
            out["footprint"] = fv_footprint()
            out["go"] = JSONObject(json: MobileMemoryJSON()).raw
            out["core"] = MobileVersion()
            if MobileRunning() { out["status"] = JSONObject(json: MobileStatusJSON()).raw }
            if out["phase"] as? String == TunnelPhase.proving.rawValue {
                out["progress"] = JSONObject(json: MobileProofProgress()).raw
            }
        #if DEBUG
            case .die:
                DebugLog.write(["ev": "die", "fp": fv_footprint()])
                MobileStop()
                DebugLog.write(["ev": "die_done", "fp": fv_footprint()])
                // What the process does in the seconds after: a jump in memory would mean a jetsam kill.
                Thread.detachNewThread {
                    for _ in 0..<100 {
                        DebugLog.write(["ev": "fp", "fp": fv_footprint(), "go": JSONObject(json: MobileMemoryJSON()).int("total")])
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
            JSONObject.array(json: MobileJournalJSON()).filter { $0.string("Act") == act }.count
        }
    #endif

    // MARK: Bring-up

    private var isStopping: Bool { lock.withLock { stopping } }

    private func set(_ s: [String: Any]) { lock.withLock { snapshot = s } }

    private func bringUp(_ conf: [String: Any]) {
        guard let source = conf[TunnelIPC.sourceKey] as? String, !source.isEmpty else { return fail(.noCatalogue) }
        var text = source
        var fromSaved = false
        if source.isURL {
            let fetched = Fetched(JSONObject(json: MobileFetchCatalogue(source)))
            if isStopping { return }
            if fetched.ok {
                text = fetched.text
                CatalogueCache.save(text, for: source)
                lock.withLock {
                    catalogue = ["title": fetched.title, "paths": fetched.paths, "refreshed_ms": Self.nowMs]
                }
            } else if let saved = CatalogueCache.load(for: source) ?? conf[TunnelIPC.savedKey] as? String {
                text = saved
                fromSaved = true
            } else {
                return fail(.catalogue, fetched.error)
            }
        }

        _ = firstPath.wait(timeout: .now() + 1)
        MobileSetMemoryLimit(Self.goMemoryLimit)
        do {
            socksPort = try startCore(text, network: network())
        } catch {
            return fail(.catalogue, (error as NSError).localizedDescription)
        }

        var attempt = 1
        var lastError = ""
        while !isStopping {
            set(["phase": TunnelPhase.proving.rawValue, "attempt": attempt, "error": lastError])
            let proof = JSONObject(json: MobileProveDelivery("", Self.proofTimeoutMs))
            if isStopping { return }
            if proof.bool("ok") { return route(proof, fromSaved: fromSaved) }
            lastError = proof.string("error")
            set(["phase": TunnelPhase.proving.rawValue, "attempt": attempt, "error": lastError])
            _ = retryWake.wait(timeout: .now() + Self.retryDelays[min(attempt, Self.retryDelays.count) - 1])
            attempt += 1
        }
    }

    /// Starts the switchboard on a random loopback port, retrying if the port is taken.
    private func startCore(_ text: String, network: String) throws -> Int {
        var last: NSError?
        for _ in 0..<5 {
            let port = Int.random(in: 20_000..<60_000)
            var err: NSError?
            if MobileStart(text, port, network, &err) { return port }
            guard let err, err.localizedDescription.contains("address already in use") else {
                throw err ?? Self.error(.catalogue, "start")
            }
            last = err
        }
        throw last ?? Self.error(.catalogue, "start")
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
        let fd = fv_tun_fd()
        guard fd >= 0 else { return fail(.establish, "no utun descriptor") }
        let config = HevConfig.yaml(socksPort: socksPort, user: MobileSocksUser(), pass: MobileSocksPass())
        startHev(config, fd: fd)
        // A bad config ends hev at once; give it that moment before calling the tunnel up.
        Thread.sleep(forTimeInterval: 0.2)
        guard lock.withLock({ hevRunning }) else { return fail(.tunnel) }
        set([
            "phase": TunnelPhase.on.rawValue, "proof": proof.raw, "since_ms": Self.nowMs, "from_saved": fromSaved,
        ])
        finishStart(nil)
        startWatchdog()
    }

    private static func networkSettings() -> NEPacketTunnelNetworkSettings {
        let s = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
        let v4 = NEIPv4Settings(addresses: [HevConfig.tunV4], subnetMasks: ["255.255.255.255"])
        v4.includedRoutes = [NEIPv4Route.default()]
        s.ipv4Settings = v4
        let v6 = NEIPv6Settings(addresses: [HevConfig.tunV6], networkPrefixLengths: [128])
        v6.includedRoutes = [NEIPv6Route.default()]
        s.ipv6Settings = v6
        let dns = NEDNSSettings(servers: [HevConfig.dns])
        dns.matchDomains = [""]
        s.dnsSettings = dns
        s.mtu = NSNumber(value: HevConfig.mtu)
        return s
    }

    private func startHev(_ config: String, fd: Int32) {
        lock.withLock { hevRunning = true }
        let thread = Thread { [weak self] in
            let bytes = Array(config.utf8)
            _ = bytes.withUnsafeBufferPointer { hev_socks5_tunnel_main_from_str($0.baseAddress, UInt32($0.count), fd) }
            self?.lock.withLock { self?.hevRunning = false }
        }
        thread.name = "hev-socks5-tunnel"
        hevThread = thread
        thread.start()
    }

    // MARK: Watchdog and teardown

    private func startWatchdog() {
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "app.farvater.tunnel.watchdog"))
        var misses = 0
        timer.schedule(deadline: .now() + Self.watchdogInterval, repeating: Self.watchdogInterval)
        timer.setEventHandler { [weak self] in
            guard let self, !self.isStopping else { return }
            self.sampleFootprint()
            let hev = self.lock.withLock { self.hevRunning }
            let core = MobileRunning()
            let socks = core && fv_socks_alive(Int32(self.socksPort), 1000) == 1
            let alive = hev && core && socks
            #if DEBUG
                var line: [String: Any] = ["ev": "tick", "fp": fv_footprint(), "go": JSONObject(json: MobileMemoryJSON()).int("total")]
                if !alive { line.merge(["hev": hev, "core": core, "socks": socks]) { $1 } }
                DebugLog.write(line)
            #endif
            misses = alive ? 0 : misses + 1
            if misses >= 2 {
                self.lock.withLock { self.stopping = true }
                self.teardown()
                self.cancelTunnelWithError(Self.error(.coreDied, "watchdog: hev \(hev), core \(core), socks \(socks)"))
            }
        }
        watchdog = timer
        timer.resume()
    }

    /// Stops the packet loop, then the switchboard (which also ends a delivery proof in flight). Safe to repeat.
    private func teardown() {
        watchdog?.cancel()
        watchdog = nil
        if lock.withLock({ hevRunning }) {
            hev_socks5_tunnel_quit()
            for _ in 0..<40 where lock.withLock({ hevRunning }) { Thread.sleep(forTimeInterval: 0.05) }
        }
        MobileStop()
    }

    private func fail(_ reason: FailReason, _ detail: String = "") {
        teardown()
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

    private func sampleFootprint() {
        let now = fv_footprint()
        guard now > lock.withLock({ peakFootprint }) else { return }
        let go = JSONObject(json: MobileMemoryJSON()).raw
        lock.withLock {
            if now > peakFootprint {
                peakFootprint = now
                peakGo = go
            }
        }
    }

    /// The network the receipts are filed under: paths behave differently on Wi-Fi and mobile.
    private func network() -> String {
        let path = paths.currentPath
        if path.usesInterfaceType(.wifi) { return "wifi" }
        if path.usesInterfaceType(.cellular) { return "cellular" }
        if path.usesInterfaceType(.wiredEthernet) { return "ethernet" }
        return path.status == .satisfied ? "other" : "unknown"
    }

    private static var nowMs: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    /// The error the app reads back with fetchLastDisconnectError. The detail is for classifying only:
    /// it can carry the catalogue address, so the app never shows it as is.
    static func error(_ reason: FailReason, _ detail: String) -> NSError {
        NSError(domain: TunnelIPC.errorDomain, code: reason.rawValue, userInfo: [NSLocalizedDescriptionKey: detail])
    }
}

/// The last catalogue that loaded from its address, kept in the extension's own container: when the
/// address doesn't answer, the tunnel starts from it. Excluded from backups (it carries the link's secret).
enum CatalogueCache {
    private static var file: URL? {
        guard let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("catalogue.json")
    }

    static func save(_ text: String, for source: String) {
        guard var url = file,
            let data = try? JSONSerialization.data(withJSONObject: ["source": source, "text": text])
        else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    /// The saved copy, only if it came from this same source.
    static func load(for source: String) -> String? {
        guard let url = file, let data = try? Data(contentsOf: url) else { return nil }
        let o = JSONObject(data: data)
        return o.string("source") == source && !o.string("text").isEmpty ? o.string("text") : nil
    }
}
