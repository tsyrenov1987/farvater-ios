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
    }

    /// From the core's JSON; nil when the provider says nothing.
    init?(json: String) {
        guard !json.isEmpty else { return nil }
        let o = JSONObject(json: json)
        guard !o.raw.isEmpty else { return nil }
        func url(_ k: String) -> URL? { o.string(k).isEmpty ? nil : URL(string: o.string(k)) }
        title = o.string("title")
        used = o.int("upload") + o.int("download")
        total = o.int("total")
        expire = o.int("expire")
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
}

/// Orden's support chat opened from this app carries `from=ios`: the chat then shows no "Cabinet" link to its own
/// payment page, and the support answers that a subscription is made in the app (App Store 3.1.1). Other links are
/// left as they are.
enum SupportLink {
    static func fromApp(_ url: URL) -> URL {
        guard var c = URLComponents(url: url, resolvingAgainstBaseURL: false), c.path.hasSuffix("/support"),
            !(c.queryItems ?? []).contains(where: { $0.name == "from" })
        else { return url }
        c.queryItems = (c.queryItems ?? []) + [URLQueryItem(name: "from", value: "ios")]
        return c.url ?? url
    }
}
