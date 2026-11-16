import FarvaterCore
import Foundation

/// The extension's last breath. iOS ends a plugin it kills (memory, a crash, a hang: NEVPNConnection error 12) without a
/// word to it, so the extension writes a small file of its own state four times a second while the tunnel comes up and
/// for the first minute and a half, then every 2.5 s, and marks it clean when the tunnel goes down by its own hand. A
/// start that finds the file unclean knows the last run was killed, and when and in what state it last breathed.
final class Breath {
    struct Sample {
        var phase: String
        var hev: Bool
        var routed: Bool
    }

    private static let fast: TimeInterval = 0.25
    private static let fastFor: TimeInterval = 90
    private static let slow: TimeInterval = 2.5

    private let url: URL?
    private let lock = NSLock()
    private var timer: DispatchSourceTimer?
    private var pressureSource: DispatchSourceMemoryPressure?
    private var startedAt = Date()
    private var count = 0
    private var pressure = ""
    private var peakKiB: Int64 = 0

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
        let go = JSONObject(json: MobileMemoryJSON())
        let (age, n, pr, peak) = lock.withLock { () -> (Int64, Int, String, Int64) in
            count += 1
            peakKiB = max(peakKiB, fp)
            return (Int64(Date().timeIntervalSince(startedAt) * 1000), count, pressure, peakKiB)
        }
        let o: [String: Any] = [
            "t": Self.nowMs, "age": age, "n": n, "phase": s.phase, "hev": s.hev, "core": MobileRunning(),
            "routed": s.routed, "pr": pr, "fp": fp, "peak": peak, "go": go.int("total") / 1024,
            "heap": go.int("heap") / 1024, "stacks": go.int("stacks") / 1024, "gr": go.int("goroutines"),
            "valve": go.int("valve"), "active": go.int("active"), "held": go.int("held") / 1024,
            "shed": go.int("shed"), "build": Self.build,
        ]
        try? JSONSerialization.data(withJSONObject: o).write(to: url, options: .atomic)
    }

    /// A previous run's unclean breath as the journal's "panic" event (the worker keeps panics with these fields):
    /// `msg` starts "died:", `why` the phase it was in, `life` how long it had run (ms), `at` when it last breathed,
    /// `mem` its memory then (KiB), `trace` the rest: the system, the model, the memory pressure seen, low power.
    static func died(_ b: [String: Any]) -> [String: Any] {
        func i(_ k: String) -> Int64 { (b[k] as? NSNumber)?.int64Value ?? 0 }
        func flag(_ k: String) -> Int { (b[k] as? Bool) == true ? 1 : 0 }
        let phase = b["phase"] as? String ?? ""
        let gapMs = max(0, nowMs - i("t"))
        let msg = "died: \(phase) after \(i("age") / 1000)s, fp \(i("fp") >> 10)M peak \(i("peak") >> 10)M go \(i("go") >> 10)M "
            + "gr \(i("gr")) flows \(i("active")) held \(i("held") >> 10)M hev \(flag("hev")) core \(flag("core")) routed \(flag("routed")) pr \(b["pr"] as? String ?? "") n \(i("n"))"
        return [
            "ev": "panic", "msg": msg, "why": "died " + phase, "life": i("age"), "at": i("t") / 1000,
            "mem": ["fp": i("fp"), "peak": i("peak"), "go": i("go"), "heap": i("heap"), "stacks": i("stacks"), "gr": i("gr"), "valve": i("valve"), "active": i("active"), "held": i("held")],
            "trace": [
                "os " + ProcessInfo.processInfo.operatingSystemVersionString, "hw " + model,
                "lpm \(ProcessInfo.processInfo.isLowPowerModeEnabled ? 1 : 0)", "gap \(gapMs / 1000)s",
                // The build that died, against the one reporting: differing, the system ended the old one to update it.
                "built \(b["build"] as? String ?? "?") now \(build)", "shed \(i("shed"))",
            ],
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
