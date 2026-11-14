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
    /// A path on a relay's site; it serves /hsub only.
    private static let plainDoor = "https://cdn2.cdn-tvzvezda-ru.ru/api"
    /// A second such door on other relays (A → НСК-1, НСК-2, wl2), F-122, 14.11.2026.
    private static let spareDoor = "https://my.larkfield.top/api"

    static func urls(_ url: String) -> [String] {
        let s = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let rest: Substring
        if let m = s.wholeMatch(of: #/https://(?:www\.)?(?:joinorden\.com|myorden\.ru|viporden\.online)(/\S*)/#.ignoresCase()) {
            rest = m.1
        } else if let m = s.wholeMatch(of: #/https://cdn2\.cdn-tvzvezda-ru\.ru/api(/hsub/\S*)/#.ignoresCase()) {
            rest = m.1   // the door's own link, when it was the one saved
        } else {
            return [url]
        }
        let path = rest.lowercased()
        let door = path.hasPrefix("/hsub/") ? [plainDoor + rest, spareDoor + rest] : []
        let service = path.hasPrefix("/hsub/") || path.hasPrefix("/sub/") ? ["https://viporden.online" + rest] : []
        return door + ["https://myorden.ru" + rest] + service + ["https://joinorden.com" + rest]
    }
}
#endif
