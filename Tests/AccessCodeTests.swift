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
}
#endif
