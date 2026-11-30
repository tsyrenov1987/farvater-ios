import Engine
import Foundation

/// The app's and the extension's way into the engine (farvater-engine, all Swift). It speaks the JSON the screens,
/// the journal and the models already read, under the same names, so nothing above it changes with the engine.
/// Every call blocks its thread until the engine answers: callers run off the main thread.
enum Core {
    static let version = "farvater-engine (Swift)"
    static let defaultProof = "https://speed.cloudflare.com/__down?bytes=262144"
    static let fallbackProof = "https://www.gstatic.com/generate_204"

    private static let lock = NSLock()
    // Guarded by lock.
    private static var device = Device()
    private static var own: [String] = []
    private static var memoryFile: URL?
    private static var run: Run?
    private static var progress: (bytes: Int64, total: Int64) = (0, -1)

    // MARK: Setup

    static func setDevice(id: String, system: String, version: String, model: String) {
        lock.withLock { device = Device(id: id, system: system, version: version, model: model) }
    }

    /// Where what the paths showed on each network is kept between runs.
    static func setMemoryFile(_ url: URL?) { lock.withLock { memoryFile = url } }

    /// The person's sites that go around the paths, over the phone's own network.
    /// `names` as the person wrote them; the rules match their ASCII form.
    static func setDirect(_ names: [String]) {
        let ascii = DirectList.names(names.joined(separator: "\n"))
        let r = lock.withLock { () -> Run? in
            own = ascii
            return run
        }
        r?.split.rules.own = ascii
    }

    /// The site names kept from what was typed or pasted, as the person reads them; anything that is no site is
    /// left out.
    static func directNames(_ input: String) -> [String] { DirectList.shown(input) }

    // MARK: Running

    static var running: Bool { lock.withLock { run != nil } }

    /// Builds the paths of the catalogue `text` (one catalogue, or `mergeCatalogues`'s text) for the network `network`.
    static func start(_ text: String, network: String) throws {
        let listing = try parse(text)
        let (file, names) = lock.withLock { (memoryFile, own) }
        let r = try Run(listing, memory: loadMemory(file), own: names)
        if !network.isEmpty { r.fan.pilot.enter(networkKey(network)) }
        let old = lock.withLock { () -> Run? in
            defer { run = r }
            return run
        }
        old?.stop()
    }

    /// The packet side: what the phone sends goes into the returned stack's `input`; what it must receive comes out
    /// through `output`. Nil when nothing runs.
    static func attach(mtu: Int, output: @escaping ([Data]) -> Void) -> PacketStack? {
        guard let r = lock.withLock({ run }) else { return nil }
        return r.attach(mtu: mtu, output: output)
    }

    /// Ends the run and keeps what it learned. Safe to repeat.
    static func stop() {
        let (r, file) = lock.withLock { () -> (Run?, URL?) in
            defer { run = nil }
            return (run, memoryFile)
        }
        guard let r else { return }
        r.stop()
        saveMemory(r.fan.pilot.remembered(), to: file)
    }

    /// The phone moved to another network (`NetworkKey`): the pilot resumes what it knows of it.
    static func setNetwork(_ network: String) {
        lock.withLock { run }?.fan.moved(to: networkKey(network))
    }

    /// The catalogue fetched again: paths that changed are built anew, with what was learned of them kept, and flows
    /// open now finish where they are. `{ok, changed, paths, error}`.
    static func reload(_ text: String) -> String {
        guard let r = lock.withLock({ run }) else { return json(["ok": false, "error": "not running"]) }
        do {
            let listing = try parse(text)
            guard !listing.samePaths(as: r.listing) else { return json(["ok": true, "changed": false, "paths": listing.cards.count]) }
            let n = try r.reload(listing, own: lock.withLock { own })
            if let file = lock.withLock({ memoryFile }) { saveMemory(r.fan.pilot.remembered(), to: file) }
            return json(["ok": true, "changed": true, "paths": n])
        } catch {
            return json(["ok": false, "error": describe(error)])
        }
    }

    // MARK: Delivery proof

    /// Fetches the proof through the paths; `{ok, bytes, ms, first_byte_ms, path, rail, error}`. A proof that brought
    /// nothing is tried once more on a small page while at least 3 s are left.
    static func proveDelivery(_ url: String = "", timeoutMs: Int) -> String {
        guard let r = lock.withLock({ run }) else { return json(["ok": false, "error": "not running"]) }
        let began = Date()
        let deadline = began.addingTimeInterval(Double(timeoutMs) / 1000)
        let first = url.isEmpty ? (r.listing.proofs.first { $0.lowercased().hasPrefix("https://") } ?? defaultProof) : url
        var out = prove(first, through: r.route, until: deadline, began: began)
        if !(out["ok"] as? Bool ?? false), (out["bytes"] as? Int ?? 0) == 0, deadline.timeIntervalSinceNow >= 3 {
            out = prove(fallbackProof, through: r.route, until: deadline, began: began)
        }
        let leader = r.fan.pilot.leader ?? ""
        out["path"] = leader
        out["rail"] = r.listing.cards.first { $0.id == leader }?.rail ?? ""
        return json(out)
    }

    /// How far the proof in flight has come: `{bytes, total}`, total -1 while unknown.
    static func proofProgress() -> String {
        let p = lock.withLock { progress }
        return json(["bytes": p.bytes, "total": p.total])
    }

    private static func prove(_ url: String, through route: Route, until deadline: Date, began: Date) -> [String: Any] {
        lock.withLock { progress = (0, -1) }
        let firstByte = Stamp()
        var ask = Web.Ask()
        ask.fields = [("user-agent", Subscription.agent), ("cache-control", "no-cache")]
        (ask.route, ask.keep, ask.limit) = (route, false, 4 << 20)
        ask.timeout = max(1, deadline.timeIntervalSinceNow)
        ask.progress = { n in
            firstByte.mark()
            lock.withLock { progress.bytes = Int64(n) }
        }
        let result = wait { () -> Result<Web.Reply, Error> in
            do { return .success(try await Web.get(url, ask)) } catch { return .failure(error) }
        }
        let ms = Int64(Date().timeIntervalSince(began) * 1000)
        let fb = firstByte.at.map { Int64($0.timeIntervalSince(began) * 1000) } ?? -1
        switch result {
        case .success(let reply):
            lock.withLock { progress = (Int64(reply.received), Int64(reply.received)) }
            var out: [String: Any] = ["ok": reply.ok, "bytes": reply.received, "ms": ms, "first_byte_ms": fb]
            if !reply.ok { out["error"] = "HTTP \(reply.status)" }
            return out
        case .failure(let error):
            let n = lock.withLock { progress.bytes }
            return ["ok": false, "bytes": Int(n), "ms": ms, "first_byte_ms": fb, "error": describe(error)]
        }
    }

    // MARK: Status

    /// What the screens draw; the same as `statusJSON`, with fewer receipts.
    static func screenStatusJSON() -> String { status(receipts: 40) }

    /// The paths, their standing and counters, and the latest receipts, for the journal.
    static func statusJSON() -> String { status(receipts: 200) }

    static func receiptsJSON() -> String {
        guard let r = lock.withLock({ run }) else { return "[]" }
        return json(r.book.recent(200).map(\.json))
    }

    private static func status(receipts: Int) -> String {
        guard let r = lock.withLock({ run }) else { return json(["paths": [Any]()]) }
        let pilot = r.fan.pilot
        let book = r.book
        let paths = pilot.standings().map { s -> [String: Any] in
            let c = book.counts(s.id)
            return [
                "id": s.id, "rail": s.rail, "server": r.server(s.id), "leader": s.leads, "deliv_mean": s.promise,
                "receipts": c.n, "p90_first_byte_ms": c.p90, "tripped": s.tripped?.rawValue ?? "",
                "tripped_left_ms": Int64(s.back * 1000), "served": s.served, "blocked": s.blocked, "asleep": false,
                "up_bytes": c.up, "down_bytes": c.down, "vol": book.volume(s.id), "answer_ms": c.answer, "answer_n": c.answers,
                "goodput_bps": Int64(s.goodput), "bond": Self.bondLegs(r.fan.route(s.id)),
            ]
        }
        let flows = r.stack.map { $0.counts.tcp + $0.counts.udp } ?? 0
        return json([
            "leader": pilot.leader ?? "", "flows": flows, "paths": paths,
            "recent_receipts": book.recent(receipts).map(\.json),
            "served": paths.reduce(0) { $0 + ($1["served"] as? Int ?? 0) },
            "blocked": paths.reduce(0) { $0 + ($1["blocked"] as? Int ?? 0) },
            "slept": book.slept, "drops": Self.drops(pilot.drops), "white": pilot.currentNetwork.hasSuffix(":wl"), "vk_open": pilot.vkOpen,
        ])
    }

    /// The legs of a bond as the journal counts them; empty for any other path.
    private static func bondLegs(_ route: Engine.Route?) -> [[String: Any]] {
        guard let bond = route as? BondClient else { return [] }
        return bond.legCounts.map { l in
            var o: [String: Any] = ["leg": l.leg, "d": l.down, "u": l.up]
            for (k, v) in [("drop", l.drops), ("back", l.backs), ("fail", l.fails), ("hg", l.hedges), ("rx", l.retx)] where v > 0 {
                o[k] = v
            }
            return o
        }
    }

    /// The receipts the pilot left out, by why, with every why the journal knows, the ones this core never has at 0.
    private static func drops(_ counted: [String: Int]) -> [String: Int] {
        var out = ["sleep": 0, "blocked": 0, "netchange": 0, "netdown": 0, "dst": 0]
        for (k, v) in counted { out[k, default: 0] += v }
        return out
    }

    /// The pilot's decisions as `{Act, AtMs, Path, Why}`: "leader: x (why)" is a `lead_change`, "x: tripped, sign" a
    /// `trip`, "x: back after sign" a `back`; the rest go by the word before the colon.
    static func journalJSON() -> String {
        guard let r = lock.withLock({ run }) else { return "[]" }
        return json(r.fan.pilot.journal.map { note -> [String: Any] in
            var e = journalEntry(note.text)
            e["AtMs"] = Int64(note.at.timeIntervalSince1970 * 1000)
            return e
        })
    }

    static func journalEntry(_ text: String) -> [String: Any] {
        if text.hasPrefix("leader: ") {
            let rest = text.dropFirst(8)
            let open = rest.firstIndex(of: "(")
            let path = (open.map { rest[..<$0] } ?? rest).trimmingCharacters(in: .whitespaces)
            let why = open.map { String(rest[rest.index(after: $0)...].dropLast(rest.hasSuffix(")") ? 1 : 0)) } ?? ""
            return ["Act": "lead_change", "Path": path, "Why": why]
        }
        if let r = text.range(of: ": tripped, ") {
            return ["Act": "trip", "Path": String(text[..<r.lowerBound]), "Why": String(text[r.upperBound...])]
        }
        if let r = text.range(of: ": back after ") {
            return ["Act": "back", "Path": String(text[..<r.lowerBound]), "Why": String(text[r.upperBound...])]
        }
        let head = text.split(separator: ":", maxSplits: 1)
        return ["Act": head.first.map { $0.replacingOccurrences(of: " ", with: "_") } ?? "", "Path": "",
                "Why": head.count > 1 ? head[1].trimmingCharacters(in: .whitespaces) : ""]
    }

    /// The process's memory, under the names the Go core gave its report; `total` is the footprint.
    static func memoryJSON() -> String {
        let flows = lock.withLock { run }?.stack.map { $0.counts.tcp + $0.counts.udp } ?? 0
        return json(["total": footprint(), "heap": 0, "stacks": 0, "goroutines": 0, "valve": 0, "shed": 0, "active": flows, "held": 0])
    }

    /// The process's physical footprint, the number iOS kills an extension by.
    static func footprint() -> Int64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return kr == KERN_SUCCESS ? Int64(info.phys_footprint) : 0
    }

    // MARK: Catalogues

    /// Fetches the catalogue at `address`: through the running tunnel first (12 s), then over the network.
    /// `{ok, text, paths, title, error, provider}`.
    static func fetchCatalogue(_ address: String) -> String { json(fetch(address)) }

    /// A catalogue from what the person typed or pasted (`resolve`): fetched when it is an address, read otherwise.
    /// `{ok, text, paths, title, error, source, provider}`.
    static func importCatalogue(_ input: String) -> String {
        let source = resolve(input)
        var out: [String: Any]
        if source.isURL {
            out = fetch(source)
        } else {
            do {
                let l = try parse(source)
                out = ["ok": true, "text": source, "paths": l.cards.count, "title": l.title]
            } catch {
                out = ["ok": false, "error": describe(error)]
            }
        }
        out["source"] = source
        return json(out)
    }

    /// Several catalogues as one: `texts` a JSON array of catalogue texts; those that can't be read are left out.
    /// `{ok, text, paths, skipped, error}`; `text` is what `start` and `reload` take.
    static func mergeCatalogues(_ texts: String) -> String {
        let all = (try? JSONSerialization.jsonObject(with: Data(texts.utf8))) as? [String] ?? []
        var kept: [String] = []
        var listings: [Listing] = []
        for t in all {
            guard let l = try? parse(t), !l.cards.isEmpty else { continue }
            kept.append(t)
            listings.append(l)
        }
        guard !kept.isEmpty else { return json(["ok": false, "error": "no catalogue could be read", "skipped": all.count]) }
        return json(["ok": true, "text": json([mergeKey: kept]), "paths": Listing.joined(listings).cards.count, "skipped": all.count - kept.count])
    }

    private static let mergeKey = "farvater_merge"

    private static func fetch(_ address: String) -> [String: Any] {
        let (dev, r) = lock.withLock { (device, run) }
        let result = wait { () -> Result<Subscription, Error> in
            if let r, let s = try? await Subscription.fetch(address, device: dev, via: r.route, timeout: 12) { return .success(s) }
            do { return .success(try await Subscription.fetch(address, device: dev, timeout: 20)) } catch { return .failure(error) }
        }
        switch result {
        case .success(let s):
            guard !s.listing.cards.isEmpty else { return ["ok": false, "error": "catalogue: no paths"] }
            var out: [String: Any] = [
                "ok": true, "text": String(decoding: s.body, as: UTF8.self), "paths": s.listing.cards.count, "title": s.listing.title,
            ]
            if let a = s.account { out["provider"] = provider(a) }
            return out
        case .failure(let error):
            return ["ok": false, "error": describe(error)]
        }
    }

    /// The account as the app's `Provider` reads it.
    static func provider(_ a: Account) -> [String: Any] {
        var p: [String: Any] = [
            "title": a.title, "upload": a.uploaded, "download": a.downloaded, "total": a.total,
            "expire": a.expires.map { Int64($0.timeIntervalSince1970) } ?? 0, "update_hours": a.refreshHours,
            "support_url": a.support, "web_url": a.site, "announce": a.notice, "renew_url": a.renew,
            "info_text": a.info, "info_color": a.infoColour, "info_button_text": a.infoButton, "info_button_url": a.infoLink,
            "invite_url": a.invite, "invite_days": a.inviteDays, "code": a.code,
        ]
        if let m = a.month { p["month"] = ["used": m.used, "cap": m.cap, "spent": m.spent] }
        if let w = a.white { p["white"] = ["used": w.used, "cap": w.cap, "spent": w.spent] }
        return p
    }

    /// One catalogue's text, or `mergeCatalogues`'s.
    static func parse(_ text: String) throws -> Listing {
        if text.hasPrefix("{\"\(mergeKey)\""),
           let o = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
           let texts = o[mergeKey] as? [String]
        {
            return Listing.joined(texts.compactMap { try? Listing(Data($0.utf8)) })
        }
        return try Listing(Data(text.utf8))
    }

    // MARK: What was pasted

    private static let invisible: Set<Unicode.Scalar> = [
        "\u{00AD}", "\u{200B}", "\u{200C}", "\u{200D}", "\u{200E}", "\u{200F}", "\u{2060}", "\u{FEFF}",
        "\u{202A}", "\u{202B}", "\u{202C}", "\u{202D}", "\u{202E}",
    ]
    private static let shareSchemes = ["vless://", "vmess://", "trojan://", "ss://", "hysteria2://", "hy2://", "tuic://", "farvater://"]
    private static let wrapping = CharacterSet(charactersIn: "\"'«»“”„()[]<>.,;:!?")

    /// What a paste means: a catalogue as is (JSON, or lines of share links), the share links among other words,
    /// the first subscription address in it, a bare address made https, or the text trimmed.
    static func resolve(_ input: String) -> String {
        let text = String(String.UnicodeScalarView(input.unicodeScalars.filter { !invisible.contains($0) }))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("{") || text.hasPrefix("[") { return text }
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        if !lines.isEmpty, lines.allSatisfy({ $0.isEmpty || isShare($0) }) { return text }
        let words = text.split(whereSeparator: { $0.isWhitespace })
            .map { $0.trimmingCharacters(in: wrapping) }
        let shares = words.filter(isShare)
        if !shares.isEmpty { return shares.joined(separator: "\n") }
        for w in words { if let s = subscription(in: w) { return s } }
        if text.range(of: #"^[\p{L}\p{N}.-]+\.\p{L}{2,}(:\d+)?/\S*$"#, options: .regularExpression) != nil { return "https://" + text }
        return text
    }

    private static func isShare(_ s: String) -> Bool {
        let l = s.lowercased()
        return shareSchemes.contains { l.hasPrefix($0) }
    }

    /// A subscription address inside one word: the word itself, its `url=`/`sub=` parameter, an address after
    /// another app's scheme (plain or percent-encoded), or `sub://` with the address in base64.
    private static func subscription(in word: String) -> String? {
        let l = word.lowercased()
        if l.hasPrefix("sub://"), let d = base64(String(word.dropFirst(6))), d.isURL { return d }
        if let c = URLComponents(string: word),
           let v = c.queryItems?.first(where: { ["url", "sub"].contains($0.name.lowercased()) })?.value, v.isURL
        {
            return v
        }
        if word.isURL { return word }
        if let r = l.range(of: "://"), let h = l.range(of: "http", range: r.upperBound..<l.endIndex) {
            let tail = String(word[h.lowerBound...])
            if tail.isURL { return tail }
        }
        if let r = l.range(of: "https%3a%2f%2f") ?? l.range(of: "http%3a%2f%2f") {
            return String(word[r.lowerBound...]).removingPercentEncoding
        }
        return nil
    }

    private static func base64(_ s: String) -> String? {
        var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        t += String(repeating: "=", count: (4 - t.count % 4) % 4)
        return Data(base64Encoded: t).map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    // MARK: Helpers

    /// The apps' network names as the pilot's keys: "wifi:<hash>", "cell", "wired".
    static func networkKey(_ name: String) -> String {
        let n = name.lowercased().trimmingCharacters(in: .whitespaces)
        switch n {
        case "cellular", "mobile": return "cell"
        case "ethernet": return "wired"
        default: return n
        }
    }

    private static func loadMemory(_ file: URL?) -> Pilot.Memory {
        guard let file, let d = try? Data(contentsOf: file), let m = try? JSONDecoder().decode(Pilot.Memory.self, from: d) else {
            return Pilot.Memory()
        }
        return m
    }

    private static func saveMemory(_ m: Pilot.Memory, to file: URL?) {
        guard let file, let d = try? JSONEncoder().encode(m) else { return }
        try? d.write(to: file, options: .atomic)
    }

    static func describe(_ error: Error) -> String {
        if let e = error as? EngineError { return "\(e)" }
        return (error as NSError).localizedDescription
    }

    static func json(_ o: Any) -> String {
        (try? JSONSerialization.data(withJSONObject: o)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    /// Runs `body` on the engine's tasks and waits for it on this thread.
    private static func wait<T>(_ body: @escaping () async -> T) -> T {
        let box = ResultBox<T>()
        let done = DispatchSemaphore(value: 0)
        let work = UncheckedBox(body)
        Task.detached {
            box.value = await work.value()
            done.signal()
        }
        done.wait()
        return box.value!
    }
}

private final class ResultBox<T>: @unchecked Sendable { var value: T? }

private struct UncheckedBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

/// The first time something happened.
private final class Stamp: @unchecked Sendable {
    private let lock = NSLock()
    private var first: Date?
    var at: Date? { lock.withLock { first } }
    func mark() { lock.withLock { if first == nil { first = Date() } } }
}

/// One run of the engine: the catalogue's paths behind a switch that a reload turns, the direct sites in front,
/// and, once traffic is routed, the packet stack and the relay.
private final class Run: @unchecked Sendable {
    private let lock = NSLock()
    private var held: (listing: Listing, fan: Fan)
    let gate: Gate
    let split: Split
    let book = Book()
    private var packets: (stack: PacketStack, relay: Relay)?

    var listing: Listing { lock.withLock { held.listing } }
    var fan: Fan { lock.withLock { held.fan } }
    var route: Route { split }
    var stack: PacketStack? { lock.withLock { packets?.stack } }

    init(_ listing: Listing, memory: Pilot.Memory, own: [String]) throws {
        guard !listing.cards.isEmpty else { throw EngineError.transport("catalogue: no paths") }
        let fan = Fan(listing, memory: memory)
        guard !fan.paths.isEmpty else { throw EngineError.transport("catalogue: no path this build can carry") }
        fan.zone = Zone(listing)
        held = (listing, fan)
        gate = Gate(fan)
        split = Split(paths: gate, rules: Run.rules(listing, own: own))
        watch(fan)
    }

    static func rules(_ listing: Listing, own: [String]) -> Split.Rules {
        var r = Split.Rules(listing, own: own)
        r.probes += [Core.defaultProof, Core.fallbackProof].compactMap { URLComponents(string: $0)?.host }
        return r
    }

    private func watch(_ fan: Fan) {
        fan.pilot.witness = { [book] r in book.file(r) }
    }

    func attach(mtu: Int, output: @escaping ([Data]) -> Void) -> PacketStack {
        let stack = PacketStack(mtu: mtu, output: output)
        let relay = Relay(stack, through: split)
        relay.names = Names()
        relay.refusesQUIC = true
        let old = lock.withLock { () -> PacketStack? in
            defer { packets = (stack, relay) }
            return packets?.stack
        }
        old?.stop()
        return stack
    }

    /// Builds the new catalogue's paths with what was learned of the old ones, on the same network.
    func reload(_ listing: Listing, own: [String]) throws -> Int {
        let (was, wasFan) = lock.withLock { held }
        let old = wasFan.pilot
        let next = Fan(listing, memory: old.remembered())
        guard !next.paths.isEmpty else { throw EngineError.transport("catalogue: no path this build can carry") }
        watch(next)
        let net = old.currentNetwork
        if !net.isEmpty { next.pilot.enter(net) }
        // The network's answer carries over; the same sites keep their schedule.
        next.zone = listing.control == was.control ? wasFan.zone : Zone(listing)
        if let v = wasFan.zone?.verdict, v != .unknown { next.pilot.heard(v) }
        lock.withLock { held = (listing, next) }
        gate.turn(to: next)
        split.rules = Run.rules(listing, own: own)
        return next.paths.count
    }

    func stop() {
        let p = lock.withLock { () -> PacketStack? in
            defer { packets = nil }
            return packets?.stack
        }
        p?.stop()
    }

    /// The path's server as the screens name it: the host of its link.
    func server(_ id: String) -> String {
        guard let card = listing.cards.first(where: { $0.id == id }) else { return "" }
        if let c = URLComponents(string: card.link), let h = c.host, !h.isEmpty { return h }
        return card.exit
    }
}

/// The route a reload turns from one set of paths to the next; flows already open stay on the old one.
private final class Gate: Route, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Route
    init(_ route: Route) { current = route }
    func turn(to route: Route) { lock.withLock { current = route } }
    func stream(to target: String) async throws -> ByteStream { try await lock.withLock { current }.stream(to: target) }
    func datagrams(to target: String) async throws -> DatagramPath { try await lock.withLock { current }.datagrams(to: target) }
}

/// The receipts as they are filed, for the screens and the journal: the latest few hundred and each path's counters.
private final class Book: @unchecked Sendable {
    struct Entry {
        var at: Date
        var r: Engine.Receipt

        var json: [String: Any] {
            [
                "at_ms": Int64(at.timeIntervalSince1970 * 1000), "path": r.path, "end": r.end.rawValue,
                "wire_ms": r.ready.map { Int64($0 * 1000) } ?? -1, "first_byte_ms": r.answer.map { Int64($0 * 1000) } ?? -1,
                "up": r.up, "down": r.down, "dur_ms": Int64(r.lasted * 1000), "dst": r.destination, "explore": r.explore,
                "sig": sign,
            ]
        }

        /// The breaker's word for how it went, as the screens' `Ending` reads it.
        var sign: String {
            if r.straddled { return "" }
            switch r.end {
            case .reset: return r.answer == nil ? "reset" : ""
            case .timeout where r.ready == nil: return "handshake"
            case .timeout, .abandoned: return r.asked && r.answer == nil ? "blackhole" : (r.stalls > 0 ? "throttle" : "")
            default: return r.stalls > 0 && r.answer != nil ? "throttle" : ""
            }
        }
    }

    struct Counts { var n = 0, up: Int64 = 0, down: Int64 = 0, answers = 0, answer: Int64 = 0, p90: Int64 = 0 }

    private let lock = NSLock()
    private var ring: [Entry] = []
    private var per: [String: (n: Int, up: Int64, down: Int64, answers: [Int64])] = [:]
    /// Answered flows by the bytes that came down, on the steps of the volume ladder: cut by a reset, stalled, ended.
    private var vol: [String: [String: [Int]]] = [:]
    private(set) var slept = 0
    /// Under 4 KB, 12 KB, 28 KB, 256 KB, 4 MB, 32 MB, 128 MB, and beyond.
    private static let ladder = [4 << 10, 12 << 10, 28 << 10, 256 << 10, 4 << 20, 32 << 20, 128 << 20]

    func file(_ r: Engine.Receipt) {
        lock.withLock {
            ring.append(Entry(at: Date(), r: r))
            if ring.count > 300 { ring.removeFirst(ring.count - 200) }
            var p = per[r.path] ?? (0, 0, 0, [])
            p.n += 1
            p.up += Int64(r.up)
            p.down += Int64(r.down)
            if let a = r.answer {
                p.answers.append(Int64(a * 1000))
                if p.answers.count > 64 { p.answers.removeFirst() }
            }
            per[r.path] = p
            if r.straddled { slept += 1 }
            if r.answer != nil, !r.straddled {
                let kind = r.end == .reset ? "flow_reset" : (r.end == .timeout || r.end == .abandoned || r.stalls > 0 ? "flow_stall" : "flow_ended")
                let step = Self.ladder.firstIndex { r.down < $0 } ?? Self.ladder.count
                var steps = vol[r.path, default: [:]][kind] ?? Array(repeating: 0, count: Self.ladder.count + 1)
                steps[step] += 1
                vol[r.path, default: [:]][kind] = steps
            }
        }
    }

    func recent(_ n: Int) -> [Entry] { lock.withLock { Array(ring.suffix(n)) } }

    /// The path's volume lists, each cut after its last step that counted anything.
    func volume(_ path: String) -> [String: [Int]] {
        lock.withLock {
            (vol[path] ?? [:]).mapValues { steps in Array(steps.prefix((steps.lastIndex { $0 > 0 } ?? -1) + 1)) }
        }
    }

    func counts(_ path: String) -> Counts {
        lock.withLock {
            guard let p = per[path] else { return Counts() }
            let sorted = p.answers.sorted()
            let p90 = sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, sorted.count * 9 / 10)]
            let mean = sorted.isEmpty ? 0 : sorted.reduce(0, +) / Int64(sorted.count)
            return Counts(n: p.n, up: p.up, down: p.down, answers: sorted.count, answer: mean, p90: p90)
        }
    }
}

#if DEBUG
    /// Debug builds only: up to two paths of every kind carry a page, 2 MB down and 1 MB up outside the tunnel, each
    /// path on its own fresh route, one line per path into the debug log. Run when the file `sweep` is put in the
    /// extension's Documents.
    extension Core {
        static func sweepRails(_ log: @escaping ([String: Any]) -> Void) async {
            guard let listing = lock.withLock({ run?.listing }) else { return }
            var picked: [String: Int] = [:]
            for card in listing.cards {
                var kind = card.rail
                if card.link.contains("mode=split") { kind += "-split" }
                if card.white { kind += "-white" }
                guard picked[kind, default: 0] < 2, let route = card.route() else { continue }
                picked[kind, default: 0] += 1
                var line: [String: Any] = ["ev": "sweep", "kind": kind, "id": card.id]
                do {
                    let page = try await exchange(route, "GET / HTTP/1.1\r\nHost: example.com\r\n", host: "example.com", limit: 15)
                    line["page"] = page.head
                    line["first_ms"] = Int(page.first * 1000)
                    var began = Date()
                    let down = try await exchange(route, "GET /__down?bytes=2000000 HTTP/1.1\r\nHost: speed.cloudflare.com\r\n",
                                                  host: "speed.cloudflare.com", limit: 40)
                    line["down_b"] = down.bytes
                    line["down_mbit"] = Double(Int(Double(down.bytes) * 80 / Date().timeIntervalSince(began) / 1e6)) / 10
                    began = Date()
                    let up = try await exchange(route, "POST /__up HTTP/1.1\r\nHost: speed.cloudflare.com\r\nContent-Length: 1000000\r\n",
                                                host: "speed.cloudflare.com", body: Data(count: 1_000_000), limit: 40)
                    line["up"] = up.head
                    line["up_mbit"] = Double(Int(8e7 / Date().timeIntervalSince(began) / 1e6)) / 10
                    route.renew()
                    line["after"] = try await exchange(route, "GET / HTTP/1.1\r\nHost: example.com\r\n", host: "example.com", limit: 15).head
                } catch {
                    line["fail"] = "\(error)".prefix(120).description
                }
                log(line)
            }
            log(["ev": "sweep_done", "kinds": picked])
        }

        private static func exchange(_ route: Engine.Route, _ head: String, host: String, body: Data = Data(), limit: TimeInterval)
            async throws -> (head: String, bytes: Int, first: TimeInterval)
        {
            let began = Date()
            return try await withThrowingTaskGroup(of: (String, Int, TimeInterval).self) { g in
                g.addTask {
                    let s = try await route.stream(to: "\(host):80")
                    defer { s.close() }
                    try await s.write(Data((head + "User-Agent: curl/8\r\nConnection: close\r\n\r\n").utf8))
                    var rest = body[...]
                    while !rest.isEmpty {
                        try await s.write(Data(rest.prefix(65536)))
                        rest = rest.dropFirst(65536)
                    }
                    var got = 0, top = "", first: TimeInterval = 0
                    while true {
                        let d = try await s.read(max: 65536)
                        if d.isEmpty { break }
                        if got == 0 { first = Date().timeIntervalSince(began); top = String(decoding: d.prefix(15), as: UTF8.self) }
                        got += d.count
                    }
                    return (top, got, first)
                }
                g.addTask {
                    try await Task.sleep(nanoseconds: UInt64(limit * 1e9))
                    throw EngineError.transport("timed out after \(Int(limit)) s")
                }
                defer { g.cancelAll() }
                return try await g.next()!
            }
        }
    }
#endif
