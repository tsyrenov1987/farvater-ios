import Foundation

/// What the Home Screen widget shows, kept in the App Group's defaults: the tunnel writes its phase and a
/// heartbeat, the app whether Pro is owned, the widget only reads. The widget says "Connected" only while
/// the heartbeat is fresh: a tunnel that died without saying so must not stay "Connected" on the Home Screen.
enum WidgetShared {
    static let group = "group.app.farvater"
    static let kind = "app.farvater.status"
    /// Without a heartbeat for this long the widget stops vouching for any state.
    static let freshFor: TimeInterval = 30 * 60

    /// The tunnel's last word: a `TunnelPhase` or "off", when "on" began, and its last heartbeat (ms since 1970).
    struct Tunnel: Equatable {
        var phase: String
        var sinceMs: Int64 = 0
        var checkedMs: Int64
    }

    enum Shown: Equatable {
        case locked, off, loading, proving
        case on(sinceMs: Int64, checkedMs: Int64)
        /// The heartbeat stopped: the state is unknown, last heard at `checkedMs`.
        case stale(checkedMs: Int64)
    }

    /// What the widget shows from when; it asks to be redrawn at `reload` (nil: only when the tunnel or the app says).
    static func timeline(pro: Bool, tunnel: Tunnel?, now: Date) -> (entries: [(at: Date, shown: Shown)], reload: Date?) {
        guard pro else { return ([(now, .locked)], nil) }
        guard let t = tunnel, t.phase != "off" else { return ([(now, .off)], nil) }
        let staleAt = Date(timeIntervalSince1970: TimeInterval(t.checkedMs) / 1000) + freshFor
        let stale = Shown.stale(checkedMs: t.checkedMs)
        // Stale: look again later, the tunnel may be back (a long sleep stops its heartbeat too).
        guard staleAt > now else { return ([(now, stale)], now + freshFor) }
        let shown: Shown =
            switch TunnelPhase(rawValue: t.phase) {
            case .on: .on(sinceMs: t.sinceMs, checkedMs: t.checkedMs)
            case .proving: .proving
            case .loading, nil: .loading
            }
        return ([(now, shown), (staleAt, stale)], staleAt)
    }

    private static var defaults: UserDefaults? { UserDefaults(suiteName: group) }

    static var pro: Bool {
        get { defaults?.bool(forKey: "pro") ?? false }
        set { defaults?.set(newValue, forKey: "pro") }
    }

    static var tunnel: Tunnel? {
        get {
            guard let d = defaults?.dictionary(forKey: "tunnel"), let phase = d["phase"] as? String else { return nil }
            return Tunnel(
                phase: phase, sinceMs: (d["since_ms"] as? NSNumber)?.int64Value ?? 0, checkedMs: (d["checked_ms"] as? NSNumber)?.int64Value ?? 0)
        }
        set {
            defaults?.set(newValue.map { ["phase": $0.phase, "since_ms": $0.sinceMs, "checked_ms": $0.checkedMs] }, forKey: "tunnel")
        }
    }
}
