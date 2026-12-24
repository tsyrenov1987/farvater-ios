import Foundation

/// What ProveDelivery measured: bytes that actually arrived, and the path that carried them.
struct Proof: Equatable {
    var ok = false
    var bytes: Int64 = 0
    var ms: Int64 = 0
    var firstByteMs: Int64 = 0
    var path = ""
    var rail = ""
    var error = ""
}

extension Proof {
    init(_ o: JSONObject) {
        self.init(
            ok: o.bool("ok"), bytes: o.int("bytes"), ms: o.int("ms"), firstByteMs: o.int("first_byte_ms"),
            path: o.string("path"), rail: o.string("rail"), error: o.string("error"))
    }
}

/// How much of the running delivery proof has arrived; `total` is -1 when the server sent no length.
struct Progress: Equatable {
    var bytes: Int64 = 0
    var total: Int64 = 0
    static let none = Progress()

    init(bytes: Int64 = 0, total: Int64 = 0) {
        self.bytes = bytes
        self.total = total
    }

    init(_ o: JSONObject) { self.init(bytes: o.int("bytes"), total: o.int("total")) }
}

/// A catalogue as fetched or pasted: `text` is what gets stored and started from.
/// A catalogue as fetched or pasted: `text` is what gets stored and started from. `source`, from an import, is what
/// the app keeps and refreshes from: the link found in what was pasted, or the text itself.
struct Fetched: Equatable {
    var ok = false
    var text = ""
    var paths = 0
    var title = ""
    var error = ""
    var source = ""
    /// What the subscription's provider says about the account (see `Provider`), as the core's JSON; empty: nothing.
    var provider = ""
}

extension Fetched {
    init(_ o: JSONObject) {
        self.init(
            ok: o.bool("ok"), text: o.string("text"), paths: Int(o.int("paths")), title: o.string("title"), error: o.string("error"),
            source: o.string("source"), provider: o.object("provider").flatMap(\.json) ?? "")
    }
}

/// When the extension fetches the catalogues again while the tunnel runs. A server that moves to another address
/// is in the next catalogue, and the core takes it with no reconnect (`Core.reload`).
enum CatalogueSchedule {
    /// The provider says nothing: once an hour.
    static let hourly: TimeInterval = 60 * 60
    static let least: TimeInterval = 30 * 60
    static let most: TimeInterval = 12 * 60 * 60
    /// A fetch that failed, or a core that could not take the catalogue now, is tried again after this.
    static let retry: TimeInterval = 5 * 60
    /// After a network change: the new network settles first, and two changes in a row fetch once.
    static let settle: TimeInterval = 10
    static let netGap: TimeInterval = 5 * 60

    /// While a start still proves delivery the catalogues are asked for every `retry` since `asked`, however lately they
    /// loaded: what it retries may be a saved copy, or a code whose term has ended since (24.12.2026: an iPhone tried
    /// such a code all night and never asked).
    static func whileProving(due: Date, asked: Date) -> Date { min(due, asked.addingTimeInterval(retry)) }

    /// `providers`: the provider JSON of each catalogue that loaded (`Fetched.provider`). update_hours is its
    /// profile-update-interval; the catalogue that asks soonest sets the pace.
    static func every(_ providers: [String]) -> TimeInterval {
        let hours = providers.map { JSONObject(json: $0).int("update_hours") }.filter { $0 > 0 }
        guard let h = hours.min() else { return hourly }
        return min(max(TimeInterval(h) * 3600, least), most)
    }

    /// The core refused the catalogue for now (a network that lets only allow-listed sites through): try soon.
    static func later(_ error: String) -> Bool { error.hasPrefix("restricted") }
}

/// One flow's receipt, as the core recorded it.
struct Receipt: Equatable {
    var atMs: Int64 = 0
    var path = ""
    var end = ""
    var wireMs: Int64 = -1
    var firstByteMs: Int64 = -1
    var up: Int64 = 0
    var down: Int64 = 0
    var durMs: Int64 = 0
    var dst = ""
    var explore = false
    /// The breaker's block signature (reset, handshake, blackhole, throttle); empty when nothing blocked the flow.
    var sig = ""
    /// Why the pilot did not weigh the flow (sleep, netchange, netdown, dst); empty when it did.
    var waived = ""
}

extension Receipt {
    init(_ o: JSONObject) {
        self.init(
            atMs: o.int("at_ms"), path: o.string("path"), end: o.string("end"), wireMs: o.int("wire_ms", -1),
            firstByteMs: o.int("first_byte_ms", -1), up: o.int("up"), down: o.int("down"), durMs: o.int("dur_ms"),
            dst: o.string("dst"), explore: o.bool("explore"), sig: o.string("sig"), waived: o.string("waived"))
    }
}

struct PathState: Equatable, Identifiable {
    var id = ""
    var rail = ""
    var server = ""
    var leader = false
    var delivMean = 0.0
    var receipts = 0
    var p90FirstByteMs: Int64 = 0
    var tripped = ""
    /// How long the breaker still avoids this path as a primary.
    var trippedLeftMs: Int64 = 0
    /// Receipts the breaker counts as served (first byte, no block signature) and as blocked; the rest closed before any answer.
    var served = 0
    var blocked = 0
    /// A hosted path whose call is down.
    var asleep = false
    /// Bytes the path carried this session, running flows and UDP included.
    var upBytes: Int64 = 0
    var downBytes: Int64 = 0
    /// At what volume the path's flows and shared connections ended on this network, as the core counts them by the
    /// steps of its ladder (flow_reset, flow_stall, flow_ended, conn_ours, conn_fin, conn_reset, conn_dead); empty
    /// with a core that does not count. For the journal, never used to choose.
    var vol: [String: [Int]] = [:]
    /// How soon the path's flows had their answer: the median from dial to first byte over the last half hour, of
    /// `answerN` flows (0 and 0 when none answered, or with a core that does not say), and the download rate while
    /// bytes flowed (0 until measured). For the journal, never used to choose.
    var answerMs: Int64 = 0
    var answerN = 0
    var goodputBps: Int64 = 0
    /// A kilbond path's legs as the core counts them (core kilbond-fleet); empty for other paths. Journal only.
    var bond: [BondLeg] = []
}

/// One leg of a kilbond path: bytes down and up, and how often it dropped, came back, or failed to.
struct BondLeg: Equatable {
    var leg = ""
    var d: Int64 = 0, u: Int64 = 0, drop: Int64 = 0, back: Int64 = 0, fail: Int64 = 0

    init(_ o: JSONObject) {
        leg = o.string("leg"); d = o.int("d"); u = o.int("u"); drop = o.int("drop"); back = o.int("back"); fail = o.int("fail")
    }

    var journal: [String: Any] {
        var o: [String: Any] = ["leg": leg, "d": d, "u": u]
        if drop > 0 { o["drop"] = drop }
        if back > 0 { o["back"] = back }
        if fail > 0 { o["fail"] = fail }
        return o
    }
}

extension PathState {
    init(_ o: JSONObject) {
        self.init(
            id: o.string("id"), rail: o.string("rail"), server: o.string("server"), leader: o.bool("leader"),
            delivMean: o.double("deliv_mean"), receipts: Int(o.int("receipts")), p90FirstByteMs: o.int("p90_first_byte_ms"),
            tripped: o.string("tripped"), trippedLeftMs: o.int("tripped_left_ms"), served: Int(o.int("served")),
            blocked: Int(o.int("blocked")), asleep: o.bool("asleep"), upBytes: o.int("up_bytes"), downBytes: o.int("down_bytes"),
            vol: (o.object("vol")?.raw ?? [:]).compactMapValues { ($0 as? [NSNumber])?.map(\.intValue) },
            answerMs: o.int("answer_ms"), answerN: Int(o.int("answer_n")), goodputBps: o.int("goodput_bps"),
            bond: o.objects("bond").map(BondLeg.init))
    }
}

/// The switchboard's status: its paths, the leader, and the latest receipts.
struct CoreStatus: Equatable {
    var leader = ""
    var flows: Int64 = 0
    var paths: [PathState] = []
    var recent: [Receipt] = []
    /// The session's receipts served and blocked on every network, the core's own probes left out (core b39c3cd);
    /// -1 when the core does not say.
    var served: Int64 = -1
    var blocked: Int64 = -1
    /// Receipts of flows the phone slept through, out of served and blocked, and the receipts the brain did not hold
    /// against a path, by why (core b6816e4); -1 and empty when the core does not say.
    var slept: Int64 = -1
    var drops: [String: Int64] = [:]
    /// The core sees a white-list network. Journal only.
    var white = false
    /// What the network said when asked directly ("zone", "open" or nothing), and whether the zone is a guess from
    /// the paths' own failures with no answer behind it. Journal only.
    var zoneVerdict = ""
    var zoneGuess = false
    static let empty = CoreStatus()
}

extension CoreStatus {
    init(_ o: JSONObject) {
        guard o.has("paths") else {
            self = .empty
            return
        }
        self.init(
            leader: o.string("leader"), flows: o.int("flows"), paths: o.objects("paths").map(PathState.init),
            recent: o.objects("recent_receipts").map(Receipt.init), served: o.int("served", -1), blocked: o.int("blocked", -1),
            slept: o.int("slept", -1), drops: (o.object("drops")?.raw ?? [:]).compactMapValues { ($0 as? NSNumber)?.int64Value },
            white: o.bool("white"), zoneVerdict: o.string("zone_verdict"), zoneGuess: o.bool("zone_guess"))
    }
}
