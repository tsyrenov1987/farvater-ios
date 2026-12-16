import Foundation
import StoreKit

/// What Orden says about the account, in the catalogue's response headers (the engine parses them).
struct Provider: Equatable {
    var title = ""
    var used: Int64 = 0
    /// The traffic cap in bytes; 0: none.
    var total: Int64 = 0
    /// Unix seconds; 0: no end.
    var expire: Int64 = 0
    var supportURL: URL?
    var webURL: URL?
    var announce = ""
    var renewURL: URL?
    var infoText = ""
    /// red, blue or green.
    var infoColor = "blue"
    var infoButtonText = ""
    var infoButtonURL: URL?
    var inviteURL: URL?
    /// Free days the next friend brings (invite-bonus); 0: the provider does not say.
    var inviteDays = 0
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
        supportURL = url("support_url").map(PayLink.fromApp)
        webURL = url("web_url")
        announce = o.string("announce")
        renewURL = url("renew_url")
        infoText = o.string("info_text")
        infoColor = o.string("info_color").isEmpty ? "blue" : o.string("info_color")
        infoButtonText = o.string("info_button_text")
        infoButtonURL = url("info_button_url")
        inviteURL = url("invite_url")
        inviteDays = Int(o.int("invite_days"))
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

/// Whether the app may point at a purchase outside the App Store: only on the United States storefront
/// (App Review Guidelines 3.1.1, 3.1.3). The invite counts as one too: it leads a friend to the provider's sign-up.
enum PayLink {
    /// Links that can lead to a purchase (renewal, the provider's site, the invite). Off in every build since 16.12.2026,
    /// before Farvater One's first App Review: the app sells in the App Store only, and shows the account, the key and
    /// Orden's support chat, nothing to buy outside it (3.1.1). Turning it on again is a decision for after approval.
    static let providerLinks = false

    static func allowed(countryCode: String?) -> Bool { countryCode == "USA" }

    static func allowed() async -> Bool {
        guard providerLinks else { return false }
        return allowed(countryCode: await Storefront.current?.countryCode)
    }

    /// Orden's support chat opened from this app carries `from=ios`: the chat then shows no "Cabinet" link to its own
    /// payment page (App Store 3.1.1). Other links are left as they are.
    static func fromApp(_ url: URL) -> URL {
        guard var c = URLComponents(url: url, resolvingAgainstBaseURL: false), c.path.hasSuffix("/support"),
            !(c.queryItems ?? []).contains(where: { $0.name == "from" })
        else { return url }
        c.queryItems = (c.queryItems ?? []) + [URLQueryItem(name: "from", value: "ios")]
        return c.url ?? url
    }

    /// A provider's notice that carries a button off the app is a pitch ("renew", "buy more traffic"): where that
    /// button may not show, the notice is left out whole, because its text alone still says "renew".
    static func showsNotice(_ p: Provider, payLink: Bool) -> Bool {
        !p.infoText.isEmpty && (payLink || p.infoButtonURL == nil)
    }
}
