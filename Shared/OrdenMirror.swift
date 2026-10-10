#if ORDEN_CODE
import Foundation

/// Where to fetch an Orden link from, in order. Since 07.10.2026 Russia cuts joinorden.com by name on most networks,
/// so an Orden link goes to the site's mirror myorden.ru first: it sits on a Russian address, answers there and abroad,
/// and hands the subscription out the way Orden's Russian door does. A subscription then goes to viporden.online
/// (10.10.2026): Orden's service name on its Russian relay, published nowhere, so a block of the site's names by name
/// leaves it standing; it has no site, so it serves subscriptions only. joinorden.com stays last, for when both are
/// down. Any other link is only itself. In Shared: the app imports with it, the tunnel refreshes with it.
/// TestFlight builds only, like AccessCode.
enum OrdenMirror {
    static func urls(_ url: String) -> [String] {
        let s = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let m = s.wholeMatch(of: #/https://(?:www\.)?(?:joinorden\.com|myorden\.ru|viporden\.online)(/\S*)/#.ignoresCase())
        else { return [url] }
        let path = m.1.lowercased()
        let service = path.hasPrefix("/hsub/") || path.hasPrefix("/sub/") ? ["https://viporden.online" + m.1] : []
        return ["https://myorden.ru" + m.1] + service + ["https://joinorden.com" + m.1]
    }
}
#endif
