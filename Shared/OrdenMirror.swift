#if ORDEN_CODE
import Foundation

/// Where to fetch an Orden link from, in order. Since 07.10.2026 Russia cuts joinorden.com by name on most networks,
/// so an Orden link goes to the site's mirror myorden.ru first: it sits on a Russian address, answers there and abroad,
/// and hands the subscription out the way Orden's Russian door does. A subscription then goes to viporden.online
/// (10.10.2026): Orden's service name on its Russian relay, published nowhere, so a block of the site's names by name
/// leaves it standing; it has no site, so it serves subscriptions only. joinorden.com stays last, for when both are
/// down. A catalogue (/hsub) is asked before all of them at the plain door (14.11.2026): the same server under a
/// relay's name, so the first hostname the app shows the network does not say whose app it is. Any other link is
/// only itself. In Shared: the app imports with it, the tunnel refreshes with it.
/// TestFlight builds only, like AccessCode.
enum OrdenMirror {
    /// A path on a relay's site; the app asks it for /hsub, and the journal goes there (`Journal.report`, F-128).
    static let plainDoor = "https://cdn2.cdn-tvzvezda-ru.ru/api"
    /// A second such door on other relays (A → НСК-1, НСК-2, wl2), F-122, 14.11.2026.
    static let spareDoor = "https://my.larkfield.top/api"

    static func urls(_ url: String) -> [String] {
        guard let rest = path(url) else { return [url] }
        let lower = rest.lowercased()
        let door = lower.hasPrefix("/hsub/") ? [plainDoor + rest, spareDoor + rest] : []
        let service = lower.hasPrefix("/hsub/") || lower.hasPrefix("/sub/") ? ["https://viporden.online" + rest] : []
        return door + ["https://myorden.ru" + rest] + service + ["https://joinorden.com" + rest]
    }

    /// The path of an Orden link, on one of its names or the plain door's; nil for any other link.
    private static func path(_ url: String) -> Substring? {
        let s = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if let m = s.wholeMatch(of: #/https://(?:www\.)?(?:joinorden\.com|myorden\.ru|viporden\.online)(/\S*)/#.ignoresCase()) {
            return m.1
        }
        if let m = s.wholeMatch(of: #/https://cdn2\.cdn-tvzvezda-ru\.ru/api(/hsub/\S*)/#.ignoresCase()) {
            return m.1   // the door's own link, when it was the one saved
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
    private static let refusal = #/HTTP 40[34]: (?:expired|revoked|monthly_limit|daily_limit)$/#

    /// Whether a failed fetch of the Orden link `source` is Orden's own refusal of the code: its term is over, it was
    /// revoked, or it ran into the month's or the day's limit. Every mirror is the same server and says the same, and a
    /// saved copy is no use: the servers refuse the same key. fvlog 14–21.11 (Android): three people whose term had ended
    /// retried the saved copy 1774 times in a week, never told why. Only the word counts, not the bare status: a
    /// firewall's or a hosting's 403 says nothing about the code; nor does any other provider's answer.
    static func refused(_ source: String, _ error: String) -> Bool {
        path(source) != nil && error.trimmingCharacters(in: .whitespacesAndNewlines).firstMatch(of: refusal) != nil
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

    /// What to keep as the source of `url` after the catalogue came from `fetchedFrom`. A door `urls` does not know (the
    /// spare one, a signed one) would leave every later fetch to that one door, so the first of `url`'s mirrors, the
    /// one that comes first anyway, is kept instead.
    static func kept(_ url: String, fetchedFrom: String) -> String {
        let tries = urls(url)
        return tries.count > 1 && urls(fetchedFrom).count == 1 ? tries[0] : fetchedFrom
    }
}
#endif
