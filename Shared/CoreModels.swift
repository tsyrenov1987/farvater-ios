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
}

extension Receipt {
    init(_ o: JSONObject) {
        self.init(
            atMs: o.int("at_ms"), path: o.string("path"), end: o.string("end"), wireMs: o.int("wire_ms", -1),
            firstByteMs: o.int("first_byte_ms", -1), up: o.int("up"), down: o.int("down"), durMs: o.int("dur_ms"),
            dst: o.string("dst"), explore: o.bool("explore"), sig: o.string("sig"))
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
}

extension PathState {
    init(_ o: JSONObject) {
        self.init(
            id: o.string("id"), rail: o.string("rail"), server: o.string("server"), leader: o.bool("leader"),
            delivMean: o.double("deliv_mean"), receipts: Int(o.int("receipts")), p90FirstByteMs: o.int("p90_first_byte_ms"),
            tripped: o.string("tripped"), trippedLeftMs: o.int("tripped_left_ms"), served: Int(o.int("served")),
            blocked: Int(o.int("blocked")), asleep: o.bool("asleep"), upBytes: o.int("up_bytes"), downBytes: o.int("down_bytes"))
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
            slept: o.int("slept", -1), drops: (o.object("drops")?.raw ?? [:]).compactMapValues { ($0 as? NSNumber)?.int64Value })
    }
}
