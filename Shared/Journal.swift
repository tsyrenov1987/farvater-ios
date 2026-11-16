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
/// changing and why the core changed it; the breaker taking a path off and the block it saw; the network kind changing
/// (Wi-Fi, mobile, wired); every 30 minutes and when the tunnel goes down, bytes, flows and blocks by kind per path,
/// and how many of its flows and shared connections ended at what volume (counts by steps of size, `JournalEvents.vol`);
/// how long the tunnel lived. Never the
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
    /// The doors without the brand in their names first (F-128, 14.11.2026): every 5 minutes a name of Orden's in the
    /// network's view would say whose app it is. Each door hands the report to the worker with the subscriber's
    /// network. Then Orden's mirror on a Russian address and its service name on the Russian relay: joinorden.com is
    /// cut by name on most Russian networks.
    static let report = [
        OrdenMirror.plainDoor + "/report/farvater",
        OrdenMirror.spareDoor + "/report/farvater",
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
    /// Blocks per path and signature since the tunnel came up, from the receipts the core lists (`sigs`).
    private var sigs: [String: [String: Int]] = [:]
    /// The newest receipt already counted into `sigs`, and ticks whose receipts did not all fit in the core's list.
    private var seenMs: Int64 = 0
    private var missed = 0
    /// Lead changes in the core's journal after this moment are the ones the next look reports.
    private var seenLookMs: Int64 = 0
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
                sigs = [:]
                missed = 0
            }
            add(p.ok ? JournalEvents.up(p, attempt: attempt) : JournalEvents.fail(p, attempt: attempt))
        }
    }

    /// The tunnel could not come up at all (`err`: the catalogue, the interface, the packet loop).
    func problem(_ err: String) { lock.withLock { add(["ev": "fail", "err": JournalEvents.errText(err)]) } }

    /// The catalogues were fetched again while traffic was routed and the core took a new one, or refused it.
    func catalogue(why: String, paths: Int, err: String) { lock.withLock { add(JournalEvents.catalogue(why: why, paths: paths, err: err)) } }

    /// A look at the running core, every `tick` while traffic is routed. `coreJournal` gives the core's decision
    /// journal (JSON), read only when the leader changed: it says why. `mem` gives the extension's memory
    /// (`JournalEvents.sum`'s `mem`), read only when a half-hour summary is due.
    /// `footprint` gives the extension's footprint now (KiB), set on a lead change as `mem.fp`: switching paths is
    /// when connections open and close.
    func look(
        _ s: CoreStatus, coreJournal: () -> String = { "[]" }, mem: () -> [String: Any]? = { nil },
        footprint: () -> Int64? = { nil }
    ) {
        guard !s.paths.isEmpty else { return }
        lock.withLock {
            let now = Self.nowMs
            if let last {
                var ev = JournalEvents.changes(last, s)
                if let i = ev.firstIndex(where: { $0["ev"] as? String == "lead" }) {
                    ev[i]["why"] = JournalEvents.leadWhy(coreJournal(), sinceMs: seenLookMs)
                    if let fp = footprint() { ev[i]["mem"] = ["fp": fp] }
                }
                ev.forEach(add)
            }
            if JournalEvents.countSigs(s.recent, after: seenMs, into: &sigs) { missed += 1 }
            seenMs = s.recent.map(\.atMs).max() ?? seenMs
            last = s
            seenLookMs = now - Int64(Self.tick * 1000)
            if now - sumAtMs >= Self.sumMs {
                add(JournalEvents.sum(s, durMs: now - upAtMs, sigs: sigs, missed: missed, mem: mem()))
                sumAtMs = now
            }
        }
    }

    /// The extension's footprint came near the system's limit: `JournalEvents.memHigh`, written at once, so it is
    /// kept even when the extension is killed the next moment.
    func memHigh(_ mem: [String: Any], _ s: CoreStatus) {
        lock.withLock {
            guard upAtMs != 0 else { return }
            add(JournalEvents.memHigh(mem, s))
        }
    }

    /// The core died of a panic before this start (`JournalEvents.goPanic`, from the file the runtime wrote).
    func panicked(_ event: [String: Any]?) {
        guard let event else { return }
        lock.withLock { add(event) }
    }

    /// The tunnel went down for `why`; `s` is the core's last state, nil when it is already gone; `mem` the
    /// extension's memory, as in `look`.
    func down(_ why: String, _ s: CoreStatus?, mem: [String: Any]? = nil) {
        lock.withLock {
            guard upAtMs != 0 else { return }
            let life = Self.nowMs - upAtMs
            if let s, !s.paths.isEmpty {
                _ = JournalEvents.countSigs(s.recent, after: seenMs, into: &sigs)
                add(JournalEvents.sum(s, durMs: life, sigs: sigs, missed: missed, mem: mem))
            }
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

    /// An event from the app, not the tunnel (`JournalEvents.lost`): it waits in the store with the tunnel's events
    /// and goes out with them the next time the tunnel runs. With consent only, like the rest.
    static func note(_ event: [String: Any]) {
        guard JournalStore.consent == true else { return }
        var e = event
        e["ts"] = nowMs / 1000
        JournalStore.events = Array((JournalStore.events + [e]).suffix(max))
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
        ["ev": "fail", "err": errText(p.error), "ms": p.ms, "try": attempt]
    }

    /// An error for the journal: without Go's `Get "<probe URL>": ` prefix, which used to fill all 48 characters and
    /// hide the reason (fvlog audit 16.11), and at most 120 characters.
    static func errText(_ err: String) -> String {
        String(err.replacing(#/^(Get|Post|Head) "[^"]*": /#, with: "").prefix(120))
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

    /// The core's names for its counts by volume and the journal's: flows that had an answer, by the bytes that came
    /// down (fr: cut by a reset, fs: stalled, fe: ended otherwise), and connections the path's flows shared, by the
    /// bytes both ways (co: we let it go, cf: the server closed it, cr: it broke, cd: it went silent).
    static let vol = [
        ("flow_reset", "fr"), ("flow_stall", "fs"), ("flow_ended", "fe"),
        ("conn_ours", "co"), ("conn_fin", "cf"), ("conn_reset", "cr"), ("conn_dead", "cd"),
    ]

    /// How many paths a sum names.
    static let sumPaths = 32

    /// Bytes and flows of the paths that did anything this session: the leader first, then the busiest (flows, then
    /// bytes), so a path that carried much is not cut off by its place in the catalogue. `sigs`: blocks per path by
    /// signature (throttle and reset come after the first byte, so the app saw the flow stop; blackhole and handshake
    /// come before it, so another path could take the flow over); `missed`: looks whose receipts did not all fit.
    /// `vol`, with a core that counts it: at what volume the path's flows and shared connections ended on this network.
    /// `ans` and `an`, with a core that says: the median time from dial to first byte and of how many flows; `bps`: the
    /// download rate while bytes flowed.
    /// `srv` and `blk`: the session's served and blocked receipts on every network, what Orden reads the half-hour
    /// windows from (a path's own counts change with the network). `mem`: the extension's memory in KiB, `fp` now
    /// and `peak` since the start, `go` the core's share and `peak_go` its share at the peak; iOS kills a tunnel
    /// extension past about 50 MiB with no word to anyone, so a summary near it says why a session ends in silence.
    static func sum(_ s: CoreStatus, durMs: Int64, sigs: [String: [String: Int]] = [:], missed: Int = 0, mem: [String: Any]? = nil)
        -> [String: Any]
    {
        let paths = s.paths.filter { $0.leader || $0.served + $0.blocked > 0 || $0.downBytes > 0 }
            .sorted {
                if $0.leader != $1.leader { return $0.leader }
                let a = $0.served + $0.blocked, b = $1.served + $1.blocked
                return a != b ? a > b : $0.downBytes > $1.downBytes
            }.prefix(sumPaths)
            .map { p -> [String: Any] in
                var o: [String: Any] = [
                    "id": p.id, "rail": p.rail, "lead": p.leader, "served": p.served, "blocked": p.blocked,
                    "down": p.downBytes, "up": p.upBytes, "tripped": p.tripped,
                ]
                if let by = sigs[p.id], !by.isEmpty { o["sigs"] = by }
                let v = Dictionary(uniqueKeysWithValues: vol.compactMap { core, short in
                    p.vol[core].flatMap { $0.contains { $0 > 0 } ? (short, $0) : nil }
                })
                if !v.isEmpty { o["vol"] = v }
                if p.answerN > 0 { o["ans"] = p.answerMs; o["an"] = p.answerN }
                if p.goodputBps > 0 { o["bps"] = p.goodputBps }
                if !p.bond.isEmpty { o["bond"] = p.bond.map(\.journal) }
                return o
            }
        var out: [String: Any] = ["ev": "sum", "dur": durMs, "paths": Array(paths)]
        if s.served >= 0 && s.blocked >= 0 { out["srv"] = s.served; out["blk"] = s.blocked }
        // Flows the phone slept through, out of srv and blk, and the receipts the brain did not hold against a path.
        if s.slept >= 0 { out["slp"] = s.slept }
        let drops = s.drops.filter { $0.value > 0 }
        if !drops.isEmpty { out["drop"] = drops }
        if s.white { out["white"] = 1 }
        if s.vkOpen { out["vko"] = 1 }
        if missed > 0 { out["missed"] = missed }
        if let mem, !mem.isEmpty { out["mem"] = mem }
        return out
    }

    /// A "cat" event: `why` the refresh ran (timer, net), `flows` the paths the core runs now, `err` its refusal.
    static func catalogue(why: String, paths: Int, err: String) -> [String: Any] {
        var out: [String: Any] = ["ev": "cat", "why": why, "flows": paths]
        if !err.isEmpty { out["err"] = errText(err) }
        return out
    }

    /// A "memhi" event: `mem` as in `sum` (KiB; `heap`, `stacks`, `gr`, `valve` the core's parts), the leading path
    /// and its rail, and `flows` open now.
    static func memHigh(_ mem: [String: Any], _ s: CoreStatus) -> [String: Any] {
        var out: [String: Any] = ["ev": "memhi", "mem": mem, "flows": s.flows]
        if !s.leader.isEmpty {
            out["path"] = s.leader
            if let rail = s.paths.first(where: { $0.id == s.leader })?.rail { out["rail"] = rail }
        }
        return out
    }

    /// The tunnel went down with no `down` of its own, and iOS kept the error (`fetchLastDisconnectError`): a "lost"
    /// event with `err`, the error's domain (less "ErrorDomain") and code, `under` the underlying one the same way,
    /// and `msg`, its text with addresses and names masked. A plugin iOS killed (memory, a crash) ends this way.
    static func lost(_ e: NSError) -> [String: Any] {
        func short(_ e: NSError) -> String { "\(e.domain.replacing("ErrorDomain", with: "")) \(e.code)" }
        var out: [String: Any] = ["ev": "lost", "err": short(e)]
        if let u = e.userInfo[NSUnderlyingErrorKey] as? NSError { out["under"] = short(u) }
        let msg = e.userInfo[NSLocalizedDescriptionKey] as? String ?? ""
        if !msg.isEmpty { out["msg"] = String(mask(msg).prefix(96)) }
        return out
    }

    /// Counts the blocked receipts newer than `after` into `into` (path → signature → flows). True when the list may
    /// have lost some: it is full and even its oldest receipt is new.
    @discardableResult
    static func countSigs(_ recent: [Receipt], after: Int64, into: inout [String: [String: Int]]) -> Bool {
        let fresh = recent.filter { $0.atMs > after }
        for r in fresh where !r.sig.isEmpty { into[r.path, default: [:]][r.sig, default: 0] += 1 }
        return after > 0 && recent.count >= 50 && fresh.count == recent.count
    }

    /// Why the core changed its leader, from its decision journal (`[{AtMs, Act, Why, Path}]`): the lead decisions
    /// after `sinceMs`, oldest first, as "act path: why", joined by "; " and kept short.
    static func leadWhy(_ coreJournal: String, sinceMs: Int64) -> String {
        let lead = JSONObject.array(json: coreJournal).filter { $0.string("Act").hasPrefix("lead_") && $0.int("AtMs") > sinceMs }
        let text = lead.suffix(4).map { "\($0.string("Act")) \($0.string("Path")): \($0.string("Why"))" }.joined(separator: "; ")
        return String(text.prefix(160))
    }

    /// What the Go runtime printed when the core died (`MobileSetCrashFile`), as a "panic" event: "msg", its first
    /// line ("panic: …", "fatal error: …"), and "trace", the functions of the goroutine that died, outside the
    /// runtime, with the file and line in the core; "at", when (`at`, seconds). Nil when `text` is not such a report.
    /// iOS's own crash record shows only an offset in the core, which has no symbols.
    static func goPanic(_ text: String, at: Int64) -> [String: Any]? {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).prefix(4000).map(String.init)
        guard let first = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return nil }
        let msg = lines[first].trimmingCharacters(in: .whitespaces)
        guard msg.hasPrefix("panic:") || msg.hasPrefix("fatal error:") || msg.hasPrefix("fatal ") else { return nil }
        var trace: [String] = []
        if var i = lines.firstIndex(where: { $0.hasPrefix("goroutine ") }) {
            i += 1
            while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).isEmpty && trace.count < 16 {
                let fn = lines[i]
                let loc = i + 1 < lines.count && lines[i + 1].hasPrefix("\t") ? lines[i + 1] : nil
                i += loc == nil ? 1 : 2
                if fn.hasPrefix("\t") { continue }
                let created = fn.hasPrefix("created by ")
                var name = created ? String(fn.dropFirst("created by ".count)) : fn
                if let r = name.range(of: " in goroutine") { name = String(name[..<r.lowerBound]) }
                name = funcName(name)
                if !created && (name.hasPrefix("runtime.") || name.hasPrefix("internal/") || name == "panic") { continue }
                var whereAt = ""
                if let loc {
                    var l = loc.trimmingCharacters(in: .whitespaces)
                    if let r = l.range(of: " +0x") { l = String(l[..<r.lowerBound]) }
                    whereAt = String(l.split(separator: "/").last ?? "")
                }
                trace.append(String(((created ? "by " : "") + name + (whereAt.isEmpty ? "" : " \(whereAt)")).prefix(96)))
            }
        }
        return ["ev": "panic", "msg": String(mask(msg).prefix(160)), "trace": trace, "at": at]
    }

    /// "github.com/tsyrenov1987/farvater-core/switchboard.(*flow).serve(0x4000…, …)" → "switchboard.(*flow).serve".
    private static func funcName(_ line: String) -> String {
        var cut = line.endIndex
        if line.hasSuffix(")") {
            // The argument list is the last "(" that is not part of a receiver "(*T)".
            var depth = 0
            var k = line.endIndex
            while k > line.startIndex {
                k = line.index(before: k)
                if line[k] == ")" { depth += 1 }
                if line[k] == "(" {
                    depth -= 1
                    if depth == 0 {
                        cut = k
                        break
                    }
                }
            }
        }
        let name = String(line[..<cut])
        let module = "github.com/tsyrenov1987/farvater-core/"
        return name.hasPrefix(module) ? String(name.dropFirst(module.count)) : name
    }

    /// Addresses and site names out of a panic's message: a dial error carries where it went.
    static func mask(_ s: String) -> String {
        var out = s.replacing(#/\b\d{1,3}(?:\.\d{1,3}){3}\b/#, with: "<ip>")
        // An IPv6 address has a "::" or seven colons; "12:30:45" is a time.
        // NSRegularExpression: Swift Regex has no lookbehind.
        let v6 = try! NSRegularExpression(pattern: "(?<![0-9A-Za-z:])(?:[0-9a-fA-F]{0,4}:){2,7}[0-9a-fA-F]{0,4}(?![0-9A-Za-z:])")
        for m in v6.matches(in: out, range: NSRange(out.startIndex..., in: out)).reversed() {
            guard let r = Range(m.range, in: out) else { continue }
            let v = out[r]
            if v.contains("::") || v.filter({ $0 == ":" }).count >= 7 { out.replaceSubrange(r, with: "<ip>") }
        }
        let codeExt: Set<String> = ["so", "go", "kt", "java", "cc", "cpp", "rs", "swift", "c", "h"]
        return out.replacing(#/\b[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.([A-Za-z]{2,24})\b/#) { m in
            codeExt.contains(m.output.1.lowercased()) ? String(m.output.0) : "<name>"
        }
    }
}
#endif
