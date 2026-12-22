#if ORDEN_CODE
import Foundation

/// The days Orden's server gave back for the silence `DayLog` counted, and asking it. The phone sends the date and the
/// minutes of silence, nothing else; the server decides (paid term, its own traffic marks, ten days in thirty) and
/// answers for every day it knows, so another phone of the same person shows them too. The tunnel asks as soon as a day
/// has enough silence, the app when it opens: a person whose VPN is silent may have turned it off.
struct DayCredit: Codable, Equatable {
    /// "on": the days are given back; "count": the server only counts them; "off": it does not look at them yet, and
    /// the phone keeps them.
    var mode = "off"
    /// The server's word by date, `credited` and the refusals (worker `src/credit.js`, `creditDay`).
    var days: [String: String] = [:]
    /// The minutes of silence each date was last sent with.
    var sent: [String: Int] = [:]
    /// Not to be asked before; when it last answered.
    var next = Date.distantPast
    private var answered = Date.distantPast
    /// The access code these belong to, and the first day it was used on this phone: the days before were another's.
    private var code = ""
    private var since = 0

    static let given = "credited"
    /// Not the server's: the day belongs to the code before this one.
    static let other = "other"
    static let retry: TimeInterval = 600
    static let refused: TimeInterval = 86400
    static let off: TimeInterval = 6 * 3600
    static let look: TimeInterval = 3600
    /// The server takes no more stretches of silence in a day (`quietSpans`).
    static let spans = 48
    /// It holds a day against its traffic marks for this long, and takes more silence for one it refused as "traffic".
    private static let marks = 6

    init() {}

    init(json: Data?) { self = json.flatMap { try? JSONDecoder().decode(DayCredit.self, from: $0) } ?? DayCredit() }

    var json: Data { (try? JSONEncoder().encode(self)) ?? Data("{}".utf8) }

    /// What the server said about `day`; `other` for one before this code came to the phone.
    func word(_ day: Int) -> String? { days[DayLog.name(day)] ?? (day < since ? Self.other : nil) }

    /// The last day given back, "" when there is none.
    var lastGiven: String { days.filter { $0.value == Self.given }.keys.max() ?? "" }

    /// The days to send now: enough silence, and no word from the server, or a "traffic" that more silence may change.
    func due(_ log: DayLog, now: Date = Date()) -> [[String: Any]] {
        guard now >= next else { return [] }
        let today = DayLog.today(now)
        return log.days.filter { day, d in
            guard d.quietMinutes >= DayLog.credit, day >= since, day > today - DayLog.keep + 1 else { return false }
            let name = DayLog.name(day)
            guard let word = days[name] else { return true }
            return word == "traffic" && day > today - Self.marks && d.quietMinutes > sent[name] ?? 0
        }.sorted { $0.key < $1.key }.map { day, d in
            let longest = d.quiet.sorted { $0[1] - $0[0] > $1[1] - $1[0] }.prefix(Self.spans).sorted { $0[0] < $1[0] }
            return ["d": DayLog.name(day), "quiet": longest]
        }
    }

    /// Takes the server's answer to `asked`. nil: no door answered.
    mutating func take(_ reply: Reply?, asked: [[String: Any]], now: Date = Date()) {
        next = now + (reply == .refused ? Self.refused : Self.retry)
        guard reply != nil else { return }
        answered = now
        switch reply {
        case nil, .refused: return
        case .said(let mode, let said):
            self.mode = mode
            guard mode != "off" else { return next = now + Self.off }
            days.merge(said) { $1 }
            for a in asked {
                guard let d = a["d"] as? String, let q = a["quiet"] as? [[Int]] else { continue }
                sent[d] = q.reduce(0) { $0 + $1[1] - $1[0] }
            }
            let oldest = DayLog.name(DayLog.today(now) - 2 * DayLog.keep)
            days = days.filter { $0.key > oldest }
            sent = sent.filter { $0.key > oldest }
        }
    }

    // MARK: Asking

    enum Reply: Equatable {
        case said(mode: String, days: [String: String])
        /// The code is unknown or turned off, or was asked about too often.
        case refused
    }

    /// The doors that take a POST, as for the journal and the purchase.
    static let urls = [
        OrdenMirror.plainDoor + "/credit/day", "https://myorden.ru/api/credit/day", "https://api.ordenclub.org/credit/day",
    ]

    static func request(_ auth: (key: String, value: String), _ asked: [[String: Any]]) async -> Reply? {
        guard let body = try? JSONSerialization.data(withJSONObject: [auth.key: auth.value, "days": asked]) else { return nil }
        for address in urls {
            guard let url = URL(string: address) else { continue }
            var ask = URLRequest(url: url, timeoutInterval: 10)
            ask.httpMethod = "POST"
            ask.setValue("application/json", forHTTPHeaderField: "Content-Type")
            ask.httpBody = body
            guard let (data, response) = try? await URLSession.shared.data(for: ask),
                let status = (response as? HTTPURLResponse)?.statusCode
            else { continue }
            if let reply = reply(status: status, body: data) { return reply }
        }
        return nil
    }

    /// nil: not the server's own answer (a door that does not know the path, a page of the network's), try the next.
    static func reply(status: Int, body: Data) -> Reply? {
        let o = JSONObject(data: body)
        if status == 200, o.bool("ok") {
            return .said(mode: o.string("mode"), days: (o.object("days")?.raw ?? [:]).compactMapValues { $0 as? String })
        }
        return [403, 429].contains(status) && !o.string("error").isEmpty ? .refused : nil
    }

    /// What is kept for `code`, or a fresh start when the phone now has another one.
    static func kept(for code: String, now: Date = Date()) -> DayCredit {
        let kept = DayCredit(json: WidgetShared.credit)
        if kept.code == code { return kept }
        var fresh = DayCredit()
        (fresh.code, fresh.since) = (code, DayLog.today(now))
        WidgetShared.credit = fresh.json
        return fresh
    }

    /// Sends what is due and keeps the answer; with `anyway` asks even with nothing to send, at most once an hour.
    static func sync(_ sources: [String], anyway: Bool = false) async {
        guard let auth = JournalEvents.auth(sources) else { return }
        let was = kept(for: auth.value), now = Date()
        let asked = was.due(DayLog(json: WidgetShared.days), now: now)
        guard !asked.isEmpty || anyway && now >= max(was.next, was.answered + look) else { return }
        let reply = await request(auth, asked)
        // The other of the tunnel and the app may have asked meanwhile.
        var kept = kept(for: auth.value)
        kept.take(reply, asked: asked)
        WidgetShared.credit = kept.json
    }
}
#endif
