import Foundation

/// The extension's last breath. iOS ends a plugin it kills (memory, a crash, a hang: NEVPNConnection error 12) without a
/// word to it, so the extension writes a small file of its own state four times a second while the tunnel comes up and
/// for the first minute and a half, then every 2.5 s, and marks it clean when the tunnel goes down by its own hand. A
/// start that finds the file unclean knows the last run was killed, and when and in what state it last breathed.
final class Breath {
    struct Sample {
        var phase: String
        var loop: Bool
        var routed: Bool
    }

    private static let fast: TimeInterval = 0.25
    private static let fastFor: TimeInterval = 90
    private static let slow: TimeInterval = 2.5
    /// The system judges wakeups and CPU time over minutes: the rates look back this far, and up to twice it.
    private static let window: Int64 = 300_000

    /// The CPU's work so far at `t` (ms): wakeups and CPU time (ms).
    struct Use {
        var t: Int64
        var wk: Int64
        var cpu: Int64
    }

    /// Wakeups a second and CPU time in percent of one core between `from` and `to`; zeros over no time.
    static func rates(from: Use, to: Use) -> (wps: Int64, cpc: Int64) {
        let ms = to.t - from.t
        guard ms > 0 else { return (0, 0) }
        return (max(0, to.wk - from.wk) * 1000 / ms, max(0, to.cpu - from.cpu) * 100 / ms)
    }

    private static func use() -> Use {
        var r = rusage()
        getrusage(RUSAGE_SELF, &r)
        func ms(_ v: timeval) -> Int64 { Int64(v.tv_sec) * 1000 + Int64(v.tv_usec) / 1000 }
        // Awake time, not the wall clock: the phone's sleep and a change of the clock are not time the CPU had.
        return Use(t: Int64(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1_000_000), wk: Int64(fv_wakeups()), cpu: ms(r.ru_utime) + ms(r.ru_stime))
    }

    private let url: URL?
    private let lock = NSLock()
    private var timer: DispatchSourceTimer?
    private var pressureSource: DispatchSourceMemoryPressure?
    private var startedAt = Date()
    private var count = 0
    private var pressure = ""
    private var peakKiB: Int64 = 0
    /// The CPU's work at two moments at least `window` apart (`marks[0]` the older): what the rates are counted from.
    private var marks: [Use] = []

    init(dir: URL?) { url = dir?.appendingPathComponent("breath.json") }

    /// The previous run's last breath, when it did not end clean: read before `start` writes over it.
    func previous() -> [String: Any]? {
        guard let url, let data = try? Data(contentsOf: url),
            let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any], o["clean"] as? Bool != true
        else { return nil }
        return o
    }

    /// Breathes until `stop`; `sample` reads the tunnel's state on the timer's own queue.
    func start(_ sample: @escaping () -> Sample) {
        let q = DispatchQueue(label: "app.farvater.tunnel.breath")
        let p = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: q)
        p.setEventHandler { [weak self] in
            guard let self else { return }
            let level = p.data.contains(.critical) ? "crit" : "warn"
            self.lock.withLock { if self.pressure != "crit" { self.pressure = level } }
            self.write(sample())
        }
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now(), repeating: Self.fast, leeway: .milliseconds(50))
        var slowed = false
        t.setEventHandler { [weak self] in
            guard let self else { return }
            self.write(sample())
            if !slowed && Date().timeIntervalSince(self.lock.withLock { self.startedAt }) > Self.fastFor {
                slowed = true
                t.schedule(deadline: .now() + Self.slow, repeating: Self.slow, leeway: .milliseconds(500))
            }
        }
        lock.withLock {
            startedAt = Date()
            marks = []
            timer = t
            pressureSource = p
        }
        p.resume()
        t.resume()
    }

    /// The tunnel went down by its own hand: the next start finds nothing to tell.
    func stop(_ why: String) {
        let (t, p) = lock.withLock { () -> (DispatchSourceTimer?, DispatchSourceMemoryPressure?) in
            defer {
                timer = nil
                pressureSource = nil
            }
            return (timer, pressureSource)
        }
        t?.cancel()
        p?.cancel()
        guard let url else { return }
        try? JSONSerialization.data(withJSONObject: ["clean": true, "why": why, "t": Self.nowMs]).write(to: url, options: .atomic)
    }

    private func write(_ s: Sample) {
        guard let url else { return }
        let fp = Int64(fv_footprint() / 1024)
        let go = JSONObject(json: Core.memoryJSON())
        let u = Self.use()
        let (age, n, pr, peak, rate) = lock.withLock { () -> (Int64, Int, String, Int64, (wps: Int64, cpc: Int64)) in
            count += 1
            peakKiB = max(peakKiB, fp)
            if marks.isEmpty { marks = [u, u] }
            if u.t - marks[1].t >= Self.window { marks = [marks[1], u] }
            return (Int64(Date().timeIntervalSince(startedAt) * 1000), count, pressure, peakKiB, Self.rates(from: marks[0], to: u))
        }
        let o: [String: Any] = [
            "t": Self.nowMs, "age": age, "n": n, "phase": s.phase, "loop": s.loop, "core": Core.running,
            "routed": s.routed, "pr": pr, "fp": fp, "peak": peak, "go": go.int("total") / 1024,
            "heap": go.int("heap") / 1024, "stacks": go.int("stacks") / 1024, "gr": go.int("tasks"),
            "valve": go.int("valve"), "active": go.int("active"), "held": go.int("held") / 1024,
            "shed": go.int("shed"), "build": Self.build,
            "wk": u.wk, "cpu": u.cpu, "wps": rate.wps, "cpc": rate.cpc,
        ]
        try? JSONSerialization.data(withJSONObject: o).write(to: url, options: .atomic)
    }

    /// A previous run's unclean breath as the journal's "panic" event (the worker keeps panics with these fields):
    /// `msg` starts "died:", `why` the phase it was in, `life` how long it had run (ms), `at` when it last breathed,
    /// `mem` its memory then (KiB), `trace` the rest: the system, the model, the memory pressure seen, low power,
    /// the wakeups and the CPU time.
    static func died(_ b: [String: Any]) -> [String: Any] {
        func i(_ k: String) -> Int64 { (b[k] as? NSNumber)?.int64Value ?? 0 }
        func flag(_ k: String) -> Int { (b[k] as? Bool) == true ? 1 : 0 }
        let phase = b["phase"] as? String ?? ""
        let gapMs = max(0, nowMs - i("t"))
        let msg = "died: \(phase) after \(i("age") / 1000)s, fp \(i("fp") >> 10)M peak \(i("peak") >> 10)M go \(i("go") >> 10)M "
            + "gr \(i("gr")) flows \(i("active")) held \(i("held") >> 10)M loop \(flag("loop")) core \(flag("core")) routed \(flag("routed")) pr \(b["pr"] as? String ?? "") n \(i("n"))"
        return [
            "ev": "panic", "msg": msg, "why": "died " + phase, "life": i("age"), "at": i("t") / 1000,
            "mem": ["fp": i("fp"), "peak": i("peak"), "go": i("go"), "heap": i("heap"), "stacks": i("stacks"), "gr": i("gr"), "valve": i("valve"), "active": i("active"), "held": i("held")],
            "trace": [
                "os " + ProcessInfo.processInfo.operatingSystemVersionString, "hw " + model,
                "lpm \(ProcessInfo.processInfo.isLowPowerModeEnabled ? 1 : 0)", "gap \(gapMs / 1000)s",
                // The build that died, against the one reporting: differing, the system ended the old one to update it.
                "built \(b["build"] as? String ?? "?") now \(build)", "shed \(i("shed"))",
                // What the system's limits are checked against: wakeups and CPU time, in all and over the last
                // 5 to 10 minutes of the run (below; absent from a breath written by a build that did not count them).
            ] + (b["wk"] == nil ? [] : ["wk \(i("wk")) \(i("wps"))/s", "cpu \(i("cpu") / 1000)s \(i("cpc"))%"]),
        ]
    }

    private static var model: String {
        var u = utsname()
        uname(&u)
        return withUnsafeBytes(of: &u.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    private static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"

    private static var nowMs: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
}
