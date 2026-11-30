#if ORDEN_CODE
import Testing

@testable import Farvater

struct AccessCodeTests {
    private let link = "https://joinorden.com/hsub/ORDEN-K7M2P-X9H4C"

    @Test(arguments: [
        "ORDEN-K7M2P-X9H4C",
        "  orden-k7m2p-x9h4c\n",
        // Typed on a Russian layout: К М Р Х Н С are Cyrillic.
        "ORDEN-\u{041A}7\u{041C}2\u{0420}-\u{0425}9\u{041D}4\u{0421}",
        "ORDEN\u{2014}K7M2P\u{200B}-X9H4C\u{FEFF}",
        // A zero-width joiner would make "K" and itself one Character.
        "ORDEN-K\u{200D}7M2P-X9H4C",
        "K7M2P-X9H4C",
        "ORDEN K7M2P X9H4C",
        "ORDENK7M2PX9H4C",
        "Ваш код доступа: ORDEN-K7M2P-X9H4C. Вставьте его в приложение.",
        "https://joinorden.com/activate?code=ORDEN-K7M2P-X9H4C",
        "https://joinorden.com/hsub/orden-k7m2p-x9h4c?v=1",
    ])
    func theCodeHoweverItWasPasted(_ input: String) {
        #expect(AccessCode.link(input) == link)
    }

    @Test(arguments: [
        "https://sub.example.com/s/abc",
        "vless://11111111-2222-3333-4444-555555555555@203.0.113.10:443?security=reality&type=tcp#a",
        "ORDEN-K7M2P",
        "Подписка: HELLO-WORLD",
        "просто текст",
        "",
    ])
    func anythingElseIsLeftToTheCore(_ input: String) {
        #expect(AccessCode.link(input) == nil)
    }

    @Test(arguments: [
        "https://joinorden.com/hsub/ORDEN-K7M2P-X9H4C",
        "https://myorden.ru/hsub/ORDEN-K7M2P-X9H4C",
        "https://viporden.online/hsub/ORDEN-K7M2P-X9H4C",
        "https://www.joinorden.com/hsub/ORDEN-K7M2P-X9H4C",
        "HTTPS://JOINORDEN.COM/hsub/ORDEN-K7M2P-X9H4C",
        "https://cdn2.cdn-tvzvezda-ru.ru/api/hsub/ORDEN-K7M2P-X9H4C",
    ])
    func anOrdenLinkGoesToTheMirrorFirst(_ input: String) {
        // 14.11.2026: a catalogue is asked first under a name without the brand in it.
        #expect(OrdenMirror.urls(input) == [
            "https://cdn2.cdn-tvzvezda-ru.ru/api/hsub/ORDEN-K7M2P-X9H4C", "https://my.larkfield.top/api/hsub/ORDEN-K7M2P-X9H4C",
            "https://myorden.ru/hsub/ORDEN-K7M2P-X9H4C", "https://viporden.online/hsub/ORDEN-K7M2P-X9H4C", link,
        ])
    }

    @Test func theLinksPathAndQueryStay() {
        // A subscription token, Wi-Fi or mobile profile.
        let token = "/sub/0123456789abcdef0123456789abcdef?v=1&p=mobile"
        #expect(
            OrdenMirror.urls("https://joinorden.com" + token)
                == ["https://myorden.ru" + token, "https://viporden.online" + token, "https://joinorden.com" + token])
    }

    @Test func theServiceNameServesOnlySubscriptions() {
        // viporden.online has no site: a link to a page of the site keeps to the site's two names.
        let page = "/join?ref=x"
        #expect(OrdenMirror.urls("https://viporden.online" + page) == ["https://myorden.ru" + page, "https://joinorden.com" + page])
    }

    @Test(arguments: [
        "https://sub.example.com/s/abc",
        "https://joinorden.com.example.net/hsub/ORDEN-K7M2P-X9H4C",
        "https://notjoinorden.com/hsub/x",
        "https://viporden.online.example.net/hsub/ORDEN-K7M2P-X9H4C",
        "http://joinorden.com/hsub/ORDEN-K7M2P-X9H4C",
        "vless://11111111-2222-3333-4444-555555555555@203.0.113.10:443?security=reality&type=tcp#a",
    ])
    func anyOtherLinkIsOnlyItself(_ input: String) {
        #expect(OrdenMirror.urls(input) == [input])
    }

    /// Walks `url` with every fetch answered by `answer` ("" = the catalogue); the URLs asked, "list" when the signed list was.
    private func walk(_ url: String, doors: [String], answer: (String) -> String) -> (got: (url: String, error: String), asked: [String]) {
        var asked: [String] = []
        let got = OrdenMirror.walk(url, ok: { (g: (url: String, error: String)) in g.error.isEmpty }, doors: { asked.append("list"); return doors }) {
            asked.append($0)
            return (url: $0, error: answer($0))
        }
        return (got, asked)
    }

    @Test func theSignedDoorsComeAfterEveryBuiltInName() {
        // F-122: every built-in name cut; the signed list has a built-in door (left out) and a new one.
        let w = walk(link, doors: ["https://my.larkfield.top", "https://n.example/", "https://N.EXAMPLE"]) {
            $0.hasPrefix("https://n.example/") ? "" : "timeout"
        }
        #expect(w.got.url == "https://n.example/api/hsub/ORDEN-K7M2P-X9H4C")
        #expect(w.asked == OrdenMirror.urls(link) + ["list", w.got.url])
        // A signed door's refusal is not the last word: the next one is asked.
        let next = walk(link, doors: ["https://n.example", "https://m.example"]) {
            $0.hasPrefix("https://n.example/") ? "catalogue: HTTP 404" : $0.hasPrefix("https://m.example/") ? "" : "timeout"
        }
        #expect(next.got.url == "https://m.example/api/hsub/ORDEN-K7M2P-X9H4C")
    }

    @Test func whenNoSignedDoorAnswersTheBuiltInFailureIsTold() {
        let w = walk(link, doors: ["https://n.example"]) { $0.hasPrefix("https://n.example/") ? "catalogue: HTTP 404" : "timeout" }
        #expect(w.got.url == link && w.got.error == "timeout")
        #expect(w.asked == OrdenMirror.urls(link) + ["list", "https://n.example/api/hsub/ORDEN-K7M2P-X9H4C"])
    }

    @Test(arguments: ["https://sub.example.com/s/abc", "https://joinorden.com/sub/0123456789abcdef0123456789abcdef"])
    func anotherLinkNeverAsksForTheList(_ other: String) {
        // Another provider's link, or an Orden link with no catalogue, never makes the app look Orden's list up.
        #expect(walk(other, doors: ["https://n.example"]) { _ in "timeout" }.asked == OrdenMirror.urls(other))
    }

    @Test func theFirstAnswerEndsTheWalk() {
        let w = walk(link, doors: ["https://n.example"]) { _ in "" }
        #expect(w.asked == [OrdenMirror.urls(link)[0]])
    }

    @Test func onlyOrdensRefusalInWordsEndsTheWalkAndOutranksTheSavedCopy() {
        // fvlog 14–21.11: expired codes fell back to the saved catalogue and retried it all week.
        let door = OrdenMirror.plainDoor + "/hsub/ORDEN-K7M2P-X9H4C"
        for word in ["expired", "revoked", "monthly_limit", "daily_limit"] {
            #expect(OrdenMirror.refused(link, "catalogue: HTTP 403: \(word)"))
            #expect(OrdenMirror.refused(door, "catalogue: HTTP 403: \(word)"))
        }
        #expect(OrdenMirror.refused("https://viporden.online/sub/0123456789abcdef0123456789abcdef", "catalogue: HTTP 404: revoked"))
        // A bare status (an older core, a firewall's page), another word, another failure: the saved copy is still tried.
        for error in ["catalogue: HTTP 403", "catalogue: HTTP 404", "catalogue: HTTP 403: forbidden", "catalogue: HTTP 502: expired",
                      "catalogue: HTTP 409: expired_soon", "Get \"https://joinorden.com/hsub/x\": EOF", ""] {
            #expect(!OrdenMirror.refused(link, error))
        }
        // Another provider's link never stops on its words.
        #expect(!OrdenMirror.refused("https://sub.example.com/s/abc", "catalogue: HTTP 403: expired"))
        // The first mirror's refusal is told, not joinorden.com's timeout (cut in Russia, asked last).
        var asked: [String] = []
        let got = OrdenMirror.walk(link, ok: { (g: (url: String, error: String)) in g.error.isEmpty },
                                   stop: { OrdenMirror.refused(link, $0.error) }, doors: { asked.append("list"); return [] }) {
            asked.append($0)
            return (url: $0, error: $0.hasPrefix("https://joinorden.com/") ? "timeout" : "catalogue: HTTP 403: expired")
        }
        #expect(got.error == "catalogue: HTTP 403: expired")
        #expect(asked == [OrdenMirror.urls(link)[0]])
    }

    @Test func aDoorTheMirrorsDoNotKnowIsNotKeptAsTheSource() {
        let door = "https://cdn2.cdn-tvzvezda-ru.ru/api/hsub/ORDEN-K7M2P-X9H4C"
        #expect(OrdenMirror.kept(link, fetchedFrom: "https://n.example/api/hsub/ORDEN-K7M2P-X9H4C") == door)
        #expect(OrdenMirror.kept(link, fetchedFrom: "https://my.larkfield.top/api/hsub/ORDEN-K7M2P-X9H4C") == door)
        for known in OrdenMirror.urls(link) where !known.contains("larkfield") { #expect(OrdenMirror.kept(link, fetchedFrom: known) == known) }
        #expect(OrdenMirror.kept("https://sub.example.com/s/abc", fetchedFrom: "https://sub.example.com/s/abc") == "https://sub.example.com/s/abc")
    }

    @Test func theJournalGoesThroughTheUnbrandedDoorsFirst() {
        #expect(Journal.report == [
            "https://cdn2.cdn-tvzvezda-ru.ru/api/report/farvater",
            "https://my.larkfield.top/api/report/farvater",
            "https://myorden.ru/api/report/farvater",
            "https://viporden.online/api/report/farvater",
            "https://joinorden.com/api/report/farvater",
        ])
    }
}

/// Farvater One takes Orden's access code only: another provider's link or a catalogue's text never reaches the core.
struct CodeOnlyTests {
    @Test(arguments: ["https://example.com/sub", "vless://uuid@host:443#x", "hello"])
    func anythingButACodeIsRefused(_ input: String) async {
        #expect(await CoreBridge.importCatalogue(input).error == CoreBridge.notACode)
    }
}
#endif
