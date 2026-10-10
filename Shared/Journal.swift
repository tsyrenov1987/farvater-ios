#if ORDEN_CODE
import Foundation
import Security

/// The connection journal an Orden subscription sends to Orden, so its support sees how the tunnel behaves on the
/// person's iPhone. Only when every catalogue in use is an Orden link: the access code (or key) in it is what Orden
/// files the journal under, and another provider's paths must not reach Orden. And only with the person's consent
/// (asked in the app before anything is kept, changed in Catalogues at any time, App Store 5.1.1): without it nothing
/// is written down or sent, and the app works the same. TestFlight builds only, like AccessCode.
///
/// What goes out: the tunnel coming up (path, rail, how long the proof took) or not (the error); the leading path
/// changing; the breaker taking a path off and the block it saw; the network kind changing (Wi-Fi, mobile, wired);
/// every 30 minutes and when the tunnel goes down, bytes and flows per path; how long the tunnel lived. Never the
/// sites, addresses or contents of the person's traffic, nor which Wi-Fi it is.
///
/// Events wait in the shared keychain (`JournalStore`) until Orden takes them, so what happened with no way out is
/// sent once there is one, and the app can drop them the moment the person says no.
final class Journal: @unchecked Sendable {
    static let tick: TimeInterval = 15
    private static let sumMs: Int64 = 30 * 60_000
    private static let sendMs: Int64 = 5 * 60_000
    private static let max = 300
    private static let batch = 100
    /// Orden's mirror on a Russian address first, then its service name on the Russian relay: joinorden.com is cut by
    /// name on most Russian networks.
    private static let report = [
        "https://myorden.ru/api/report/farvater",
        "https://viporden.online/api/report/farvater",
        "https://joinorden.com/api/report/farvater",
    ]
    private static let version: String = {
        let info = Bundle.main.infoDictionary ?? [:]
        return "ios-\(info["CFBundleShortVersionString"] as? String ?? "")(\(info["CFBundleVersion"] as? String ?? ""))"
    }()

    private let auth: (key: String, value: String)
    private let lock = NSLock()
    // Guarded by lock.
    private var net = ""
    private var last: CoreStatus?
    private var upAtMs: Int64 = 0
    private var sumAtMs: Int64 = 0
    private var sentAtMs: Int64 = 0
    /// One send at a time: two would each drop the head of the queue, and the second could drop unsent events.
    private let sending = NSLock()

    private init(auth: (key: String, value: String)) { self.auth = auth }

    /// The journal of the catalogues `sources`; nil unless every one is Orden's. It writes only with consent.
    static func of(_ sources: [String]) -> Journal? { JournalEvents.auth(sources).map(Journal.init) }

    /// The phone is on `networkKey` (a `NetworkKey`); a change of kind is an event.
    func network(_ networkKey: String) {
        lock.withLock {
            let kind = JournalEvents.kind(networkKey)
            guard kind != net else { return }
            let moved = !net.isEmpty
            net = kind
            if moved { add(["ev": "net"]) }
        }
    }

    func proof(_ p: Proof, attempt: Int) {
        lock.withLock {
            if p.ok {
                upAtMs = Self.nowMs
                sumAtMs = upAtMs
                last = nil
            }
            add(p.ok ? JournalEvents.up(p, attempt: attempt) : JournalEvents.fail(p, attempt: attempt))
        }
    }

    /// The tunnel could not come up at all (`err`: the catalogue, the interface, the packet loop).
    func problem(_ err: String) { lock.withLock { add(["ev": "fail", "err": String(err.prefix(48))]) } }

    /// A look at the running core, every `tick` while traffic is routed.
    func look(_ s: CoreStatus) {
        guard !s.paths.isEmpty else { return }
        lock.withLock {
            let now = Self.nowMs
            if let last { JournalEvents.changes(last, s).forEach(add) }
            last = s
            if now - sumAtMs >= Self.sumMs {
                add(JournalEvents.sum(s, durMs: now - upAtMs))
                sumAtMs = now
            }
        }
    }

    /// The tunnel went down for `why`; `s` is the core's last state, nil when it is already gone.
    func down(_ why: String, _ s: CoreStatus?) {
        lock.withLock {
            guard upAtMs != 0 else { return }
            let life = Self.nowMs - upAtMs
            if let s, !s.paths.isEmpty { add(JournalEvents.sum(s, durMs: life)) }
            add(["ev": "down", "why": why, "life": life])
            upAtMs = 0
            last = nil
        }
    }

    /// Time to send: never sent yet, or five minutes since the last time.
    var due: Bool { lock.withLock { Self.nowMs - sentAtMs >= Self.sendMs } }

    /// Sends what waits, through Orden's mirror first; what does not get through waits for the next time. Blocks.
    func send() {
        guard JournalStore.consent == true, sending.try() else { return }
        defer { sending.unlock() }
        lock.withLock { sentAtMs = Self.nowMs }
        for _ in 0..<(Self.max / Self.batch) {
            let batch = Array(lock.withLock { JournalStore.events }.prefix(Self.batch))
            guard !batch.isEmpty,
                let body = try? JSONSerialization.data(withJSONObject: [auth.key: auth.value, "v": Self.version, "events": batch])
            else { return }
            // 403: the code was revoked, so the events have nowhere to go; they are dropped too.
            guard Self.report.contains(where: { [200, 403].contains(Self.post($0, body)) }) else { return }
            lock.withLock { JournalStore.events = Array(JournalStore.events.dropFirst(batch.count)) }
        }
    }

    /// Under lock.
    private func add(_ event: [String: Any]) {
        guard JournalStore.consent == true else { return }
        var e = event
        e["ts"] = Self.nowMs / 1000
        e["net"] = net
        // An iPhone with no way out for days keeps the latest events, not the oldest.
        JournalStore.events = Array((JournalStore.events + [e]).suffix(Self.max))
    }

    private static func post(_ url: String, _ body: Data) -> Int {
        guard let u = URL(string: url) else { return -1 }
        var req = URLRequest(url: u, timeoutInterval: 10)
        req.httpMethod = "POST"
        req.httpBody = body
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Farvater/\(version)", forHTTPHeaderField: "User-Agent")
        final class Result: @unchecked Sendable { var code = -1 }
        let result = Result()
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: req) { _, response, _ in
            result.code = (response as? HTTPURLResponse)?.statusCode ?? -1
            done.signal()
        }.resume()
        done.wait()
        return result.code
    }

    private static var nowMs: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
}

/// The person's answer and the events waiting to be sent, in the keychain group the app and the tunnel share
/// (`FarvaterKeychainGroup`, like `WidgetShared`): the tunnel reads the answer before every event, the app writes it
/// and drops the waiting events on a no. Readable after the first unlock, as the tunnel runs locked.
enum JournalStore {
    private static let service = "app.farvater.journal"
    private static let accessGroup = Bundle.main.object(forInfoDictionaryKey: "FarvaterKeychainGroup") as? String ?? ""

    /// nil until the person answered.
    static var consent: Bool? {
        get { read("consent").map { $0 == Data([1]) } }
        set { write(newValue.map { Data([$0 ? 1 : 0]) }, "consent") }
    }

    static var events: [[String: Any]] {
        get { read("events").flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [[String: Any]] } ?? [] }
        set { write(newValue.isEmpty ? nil : try? JSONSerialization.data(withJSONObject: newValue), "events") }
    }

    private static func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account,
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
        let values: [String: Any] = [
            kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        if SecItemUpdate(q as CFDictionary, values as CFDictionary) == errSecItemNotFound {
            SecItemAdd(q.merging(values) { $1 } as CFDictionary, nil)
        }
    }
}

/// The journal's events, from what the core reports; kept apart from sending so they can be tested.
enum JournalEvents {
    /// What Orden knows the catalogues `sources` by: ("code", ORDEN-…) or ("token", its key) of the first; nil
    /// unless every one is an Orden link.
    static func auth(_ sources: [String]) -> (key: String, value: String)? {
        let all = sources.map(auth)
        guard !all.isEmpty, all.allSatisfy({ $0 != nil }) else { return nil }
        return all[0]
    }

    static func auth(_ source: String) -> (key: String, value: String)? {
        let s = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let link = #/^https://(?:www\.)?(?:joinorden\.com|myorden\.ru|viporden\.online)(?:/api)?/(?:hsub|sub|singbox|vless|vlessx)/([^/?#\s]+)/#
        guard let id = s.firstMatch(of: link.ignoresCase())?.1 else { return nil }
        let code = id.uppercased(), key = id.lowercased()
        if code.wholeMatch(of: #/ORDEN-[0-9A-Z]{5}-[0-9A-Z]{5}/#) != nil { return ("code", code) }
        if key.wholeMatch(of: #/[0-9a-f]{32}/#) != nil { return ("token", key) }
        return nil
    }

    /// "wifi", "cell" or "wired" for a `NetworkKey`: which Wi-Fi it is does not leave the phone.
    static func kind(_ networkKey: String) -> String { String(networkKey.prefix { $0 != ":" }) }

    static func up(_ p: Proof, attempt: Int) -> [String: Any] {
        ["ev": "up", "path": p.path, "rail": p.rail, "ms": p.ms, "fb": p.firstByteMs, "try": attempt]
    }

    static func fail(_ p: Proof, attempt: Int) -> [String: Any] {
        ["ev": "fail", "err": String(p.error.prefix(48)), "ms": p.ms, "try": attempt]
    }

    /// What changed between two looks at the core: paths the breaker newly took off, and the leader.
    static func changes(_ before: CoreStatus, _ now: CoreStatus) -> [[String: Any]] {
        let was = Dictionary(before.paths.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [[String: Any]] = now.paths.filter { !$0.tripped.isEmpty && (was[$0.id]?.tripped ?? "").isEmpty }
            .map { ["ev": "trip", "path": $0.id, "rail": $0.rail, "sig": $0.tripped] }
        if !before.leader.isEmpty && !now.leader.isEmpty && before.leader != now.leader {
            out.append([
                "ev": "lead", "from": before.leader, "to": now.leader,
                "sig": now.paths.first { $0.id == before.leader }?.tripped ?? "",
            ])
        }
        return out
    }

    /// Bytes and flows of the paths that did anything this session, the leader first.
    static func sum(_ s: CoreStatus, durMs: Int64) -> [String: Any] {
        let paths = s.paths.filter { $0.leader || $0.served + $0.blocked > 0 || $0.downBytes > 0 }
            .sorted { $0.leader && !$1.leader }.prefix(16)
            .map { p -> [String: Any] in
                [
                    "id": p.id, "rail": p.rail, "lead": p.leader, "served": p.served, "blocked": p.blocked,
                    "down": p.downBytes, "up": p.upBytes, "tripped": p.tripped,
                ]
            }
        return ["ev": "sum", "dur": durMs, "paths": Array(paths)]
    }
}
#endif
