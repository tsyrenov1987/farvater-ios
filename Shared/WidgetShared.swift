import Foundation
import Security

/// What the Home Screen widget shows: the tunnel writes its phase and a heartbeat, the app whether it holds an
/// access code, the widget only reads. The widget says "Connected" only while the heartbeat is fresh: a tunnel that
/// died without saying so must not stay "Connected" on the Home Screen.
enum WidgetShared {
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
    static func timeline(access: Bool, tunnel: Tunnel?, now: Date) -> (entries: [(at: Date, shown: Shown)], reload: Date?) {
        guard access else { return ([(now, .locked)], nil) }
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

    /// The app holds an access code. Stored under the name it had when it meant Farvater Pro.
    static var access: Bool {
        get { read("pro") == Data([1]) }
        set { write(Data([newValue ? 1 : 0]), "pro") }
    }

    static var tunnel: Tunnel? {
        get {
            guard let data = read("tunnel"), let d = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                let phase = d["phase"] as? String
            else { return nil }
            return Tunnel(
                phase: phase, sinceMs: (d["since_ms"] as? NSNumber)?.int64Value ?? 0, checkedMs: (d["checked_ms"] as? NSNumber)?.int64Value ?? 0)
        }
        set {
            write(newValue.flatMap { try? JSONSerialization.data(withJSONObject: ["phase": $0.phase, "since_ms": $0.sinceMs, "checked_ms": $0.checkedMs]) }, "tunnel")
        }
    }

    /// Bytes the tunnel carried by day (`TrafficLog`'s JSON): the tunnel writes, the app reads.
    static var traffic: Data? {
        get { read("traffic") }
        set { write(newValue, "traffic") }
    }

    /// The minutes nothing came through by day (`DayLog`'s JSON): the tunnel writes, the app reads.
    static var days: Data? {
        get { read("days") }
        set { write(newValue, "days") }
    }

    /// What Orden's server answered about those days (`DayCredit`): whichever of the tunnel and the app asked writes it.
    static var credit: Data? {
        get { read("credit") }
        set { write(newValue, "credit") }
    }

    // They share a keychain access group (`keychain-access-groups`, the team's own prefix): unlike an
    // App Group, it needs no registering with Apple. Readable after the first unlock, as the tunnel runs locked.
    private static let accessGroup = Bundle.main.object(forInfoDictionaryKey: "FarvaterKeychainGroup") as? String ?? ""

    private static func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: kind, kSecAttrAccount as String: account,
            kSecAttrAccessGroup as String: accessGroup,
        ]
    }

    private static func read(_ account: String) -> Data? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }

    private static func write(_ data: Data?, _ account: String) {
        let q = query(account)
        guard let data else {
            SecItemDelete(q as CFDictionary)
            return
        }
        let values: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        if SecItemUpdate(q as CFDictionary, values as CFDictionary) == errSecItemNotFound {
            SecItemAdd(q.merging(values) { $1 } as CFDictionary, nil)
        }
    }
}
