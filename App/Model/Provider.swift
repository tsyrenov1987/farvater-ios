import Foundation

/// What Orden says about the account, in the catalogue's response headers (the engine parses them). Its free-text
/// notice is left out: the app shows no words the server writes.
struct Provider: Equatable {
    var title = ""
    var used: Int64 = 0
    /// The traffic cap in bytes; 0: none.
    var total: Int64 = 0
    /// Unix seconds; 0: no end.
    var expire: Int64 = 0
    var supportURL: URL?
    /// The account's code, for support and for signing in elsewhere (access-code).
    var code = ""
    /// This month's traffic against the cap that slows the account down (month-traffic).
    var month: Allowance?
    /// This month's traffic through whitelist entries against their cap (white-traffic).
    var white: Allowance?

    /// Bytes used of a cap (0: none); `spent`: the provider says the cap is reached.
    struct Allowance: Equatable {
        var used: Int64
        var cap: Int64
        var spent: Bool

        /// What is left of the cap; nothing once the provider says it is reached.
        var left: Int64 { spent ? 0 : max(cap - used, 0) }
        /// The same as a share of the cap, 0…1.
        var share: Double { cap > 0 ? min(Double(left) / Double(cap), 1) : 0 }
        /// A tenth of the cap or less is left.
        var low: Bool { cap > 0 && share <= 0.1 }
    }

    /// The last second of the year 9999: whoever sends a later end means none, and no calendar holds it.
    static let lastSecond: Int64 = 253_402_300_799

    /// The same at `now`, perhaps long after it was said (`asOf`): once the month has turned, its counts have started
    /// again, and last month's "used up" would name a wrong day.
    func at(_ now: Int64, asOf: Int64) -> Provider {
        guard Self.nextReset(now: now) > Self.nextReset(now: asOf) else { return self }
        var p = self
        p.month = month.map { Allowance(used: 0, cap: $0.cap, spent: false) }
        p.white = white.map { Allowance(used: 0, cap: $0.cap, spent: false) }
        return p
    }

    /// How long the subscription runs, as it is said in one figure.
    enum Term: Equatable { case forever, ended, days(Int), years(Int) }

    /// From the core's JSON; nil when the provider says nothing.
    init?(json: String) {
        guard !json.isEmpty else { return nil }
        let o = JSONObject(json: json)
        guard !o.raw.isEmpty else { return nil }
        func url(_ k: String) -> URL? { o.string(k).isEmpty ? nil : URL(string: o.string(k)) }
        title = o.string("title")
        used = o.int("upload") + o.int("download")
        total = o.int("total")
        let end = o.int("expire")
        expire = end <= Self.lastSecond ? end : 0
        supportURL = url("support_url").map(SupportLink.fromApp)
        code = o.string("code")
        func allowance(_ k: String) -> Allowance? {
            o.object(k).map { Allowance(used: $0.int("used"), cap: $0.int("cap"), spent: $0.bool("spent")) }
        }
        month = allowance("month")
        white = allowance("white")
    }

    /// Whole days from `now` to the end, rounded up so the last day still counts; never below zero.
    static func daysLeft(expire: Int64, now: Int64) -> Int64 { expire <= now ? 0 : (expire - now + 86_399) / 86_400 }

    /// Days; from two years on, whole years: nobody counts three thousand days.
    func term(now: Int64) -> Term {
        if expire == 0 { return .forever }
        if expire <= now { return .ended }
        let days = Int(Self.daysLeft(expire: expire, now: now))
        return days >= 730 ? .years(days / 365) : .days(days)
    }

    /// The month's traffic, or the whole plan's when the provider counts no months.
    var traffic: Allowance { month ?? Allowance(used: used, cap: total, spent: total > 0 && used >= total) }

    /// The day the month's count starts again, counted from 1970: the 1st by UTC, as Orden's server has it.
    static func nextReset(now: Int64) -> Int {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        let date = Date(timeIntervalSince1970: TimeInterval(now))
        let next = c.dateInterval(of: .month, for: date)?.end ?? date
        return Int(next.timeIntervalSince1970) / 86_400
    }
}

/// Orden's support chat opened from this app carries `from=ios`: the chat then shows no "Cabinet" link to its own
/// payment page, and the support answers that a subscription is made in the app (App Store 3.1.1). Other links are
/// left as they are.
enum SupportLink {
    /// Whether `url` is Orden's chat as `fromApp` made it.
    static func isOrden(_ url: URL) -> Bool {
        url.path.hasSuffix("/support") && ["joinorden.com", "myorden.ru", "viporden.online"].contains { h in
            url.host().map { $0 == h || $0.hasSuffix("." + h) } ?? false
        }
    }

    static func fromApp(_ url: URL) -> URL {
        guard var c = URLComponents(url: url, resolvingAgainstBaseURL: false), c.path.hasSuffix("/support"),
            !(c.queryItems ?? []).contains(where: { $0.name == "from" })
        else { return url }
        c.queryItems = (c.queryItems ?? []) + [URLQueryItem(name: "from", value: "ios")]
        return c.url ?? url
    }
}
