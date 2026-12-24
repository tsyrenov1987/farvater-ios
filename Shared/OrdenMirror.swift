#if ORDEN_CODE
import Foundation

/// Where to fetch an Orden link from, in order. Since 07.10.2026 Russia cuts joinorden.com by name on most networks,
/// so an Orden link goes to the site's mirror myorden.ru first: it sits on a Russian address, answers there and abroad,
/// and hands the subscription out the way Orden's Russian door does. A subscription is also served by viporden.online
/// (10.10.2026): Orden's service name on its Russian relay, so a block of the site's names by name leaves it standing;
/// it has no site, so it serves subscriptions only. A catalogue (/hsub) is asked there first (21.12.2026), then at the
/// spare door. joinorden.com stays last, for when the others are down. Any other link is only itself. In Shared: the
/// app imports with it, the tunnel refreshes with it.
enum OrdenMirror {
    /// Orden's service name; its API is under /api: the catalogue, the purchase, the journal (`Journal.report`, F-128).
    static let plainDoor = "https://viporden.online/api"
    /// A second door for the lists (F-122, 14.11.2026): a CDN name in front of Orden's relays. The CDN passes GET only and
    /// answers a POST with 413, so a purchase, a deletion or the journal never goes there.
    static let spareDoor = "https://my.larkfield.top/api"

    static func urls(_ url: String) -> [String] {
        guard let rest = path(url) else { return [url] }
        let lower = rest.lowercased()
        let door = lower.hasPrefix("/hsub/") ? [plainDoor + rest, spareDoor + rest] : []
        let service = lower.hasPrefix("/sub/") ? ["https://viporden.online" + rest] : []
        return door + ["https://myorden.ru" + rest] + service + ["https://joinorden.com" + rest]
    }

    /// Orden's link of the same catalogue, whichever of its names or doors `url` is on; any other link is itself. What
    /// the app and the tunnel know a catalogue by.
    static func canonical(_ url: String) -> String { path(url).map { "https://joinorden.com" + $0 } ?? url }

    /// The path of an Orden link, on one of its names or at a door; nil for any other link.
    private static func path(_ url: String) -> Substring? {
        let s = url.trimmingCharacters(in: .whitespacesAndNewlines)
        // A door's own link: builds before 117 kept the address a catalogue came from, whichever door it was.
        if let m = s.wholeMatch(of: #/https://[^/\s]+/api(/hsub/ORDEN-\S*)/#.ignoresCase()) { return m.1 }
        if let m = s.wholeMatch(of: #/https://(?:www\.)?(?:joinorden\.com|myorden\.ru|viporden\.online)(/\S*)/#.ignoresCase()) {
            return m.1
        }
        return nil
    }

    /// The catalogue of `url` at the doors of Orden's signed list (F-122): each serves Orden's API under /api, like the
    /// plain door. Hosts any of `tried` used are left out. `doors` is asked only for Orden's catalogue, so another
    /// provider's link never makes the app look Orden's list up.
    static func signed(_ url: String, doors: () -> [String], tried: [String]) -> [String] {
        guard let rest = path(url), rest.lowercased().hasPrefix("/hsub/") else { return [] }
        var used = Set(tried.compactMap(host))
        return doors().compactMap { o in host(o).flatMap { used.insert($0).inserted ? "https://\($0)/api\(rest)" : nil } }
    }

    private static func host(_ url: String) -> String? {
        guard let c = URLComponents(string: url.trimmingCharacters(in: .whitespaces)), let h = c.host, !h.isEmpty else { return nil }
        return (c.port.map { "\(h):\($0)" } ?? h).lowercased()
    }

    /// Orden's server refusing the code in words: the core puts the one-word body after the status (catalogue.refusalWord).
    private static let refusal = #/HTTP 40[34]: (expired|revoked|monthly_limit|daily_limit)(?:"\))?$/#

    /// Whether a failed fetch of the Orden link `source` is Orden's own refusal of the code: its term is over, it was
    /// revoked, or it ran into the month's or the day's limit. Every mirror is the same server and says the same, and a
    /// saved copy is no use: the servers refuse the same key. fvlog 14–21.11 (Android): three people whose term had ended
    /// retried the saved copy 1774 times in a week, never told why. Only the word counts, not the bare status: a
    /// firewall's or a hosting's 403 says nothing about the code; nor does any other provider's answer.
    static func refused(_ source: String, _ error: String) -> Bool {
        refusalWord(source, error) != nil
    }

    /// The word of that refusal, nil when it is none. An unknown code is "revoked" too.
    static func refusalWord(_ source: String, _ error: String) -> String? {
        guard path(source) != nil else { return nil }
        return error.trimmingCharacters(in: .whitespacesAndNewlines).firstMatch(of: refusal).map { String($0.1) }
    }

    /// Whether that refusal is for good: the term is over or the code was revoked. One at its month's or day's limit
    /// works again by itself.
    static func ended(_ source: String, _ error: String) -> Bool {
        refused(source, error) && !error.contains("_limit")
    }

    /// The refusal to tell when Orden turned down every one of `answers` (a catalogue's source and the error its fetch
    /// ended with, empty when it loaded or was given as text); nil while any of them may still carry.
    static func refusal(_ answers: [(source: String, error: String)]) -> String? {
        guard let first = answers.first, answers.allSatisfy({ refused($0.source, $0.error) }) else { return nil }
        return first.error
    }

    /// Fetches `url` with `get` at each of its mirrors until one gives the catalogue (`ok`) or a failure every other
    /// mirror would repeat (`stop`: Orden's refusal of the code, which a later name's timeout must not hide). When every
    /// one failed otherwise, the doors of Orden's signed list (SignedDoors, given by `doors`) not tried yet are asked
    /// too: they may stand where the built-in names were cut. When none of them answers either, the built-in names'
    /// failure is what is told.
    static func walk<T>(_ url: String, ok: (T) -> Bool, stop: (T) -> Bool = { _ in false }, doors: () -> [String], get: (String) -> T) -> T {
        let tries = urls(url)
        var got = get(tries[0])
        for next in tries.dropFirst() where !ok(got) && !stop(got) { got = get(next) }
        if ok(got) || stop(got) { return got }
        for next in signed(url, doors: doors, tried: tries) {
            let more = get(next)
            if ok(more) { return more }
        }
        return got
    }
}
#endif
