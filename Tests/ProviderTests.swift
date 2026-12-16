import Foundation
import Testing

@testable import Farvater

/// The provider's account details, as the core hands them over from the subscription's headers.
struct ProviderTests {
    @Test func readsTheCoreKeys() throws {
        let p = try #require(
            Provider(
                json: #"{"title":"Orden","upload":5,"download":10,"total":100,"expire":1700000000,"support_url":"https://s","renew_url":"https://r","invite_url":"https://myorden.ru/join?ref=x","info_text":"t","info_color":"red"}"#
            ))
        #expect(p.title == "Orden")
        #expect(p.used == 15)
        #expect(p.total == 100)
        #expect(p.expire == 1_700_000_000)
        #expect(p.supportURL?.absoluteString == "https://s")
        #expect(p.renewURL?.absoluteString == "https://r")
        #expect(p.inviteURL?.absoluteString == "https://myorden.ru/join?ref=x")
        #expect(p.infoColor == "red")
        #expect(p.webURL == nil)
    }

    @Test func readsTheAccountNumbers() throws {
        let p = try #require(
            Provider(
                json: #"{"title":"Orden","invite_days":30,"code":"ORDEN-AB12C-DE34F","month":{"used":42,"cap":300,"spent":true},"white":{"used":7,"cap":0}}"#
            ))
        #expect(p.inviteDays == 30)
        #expect(p.code == "ORDEN-AB12C-DE34F")
        #expect(p.month == Provider.Allowance(used: 42, cap: 300, spent: true))
        #expect(p.white == Provider.Allowance(used: 7, cap: 0, spent: false))
        let bare = try #require(Provider(json: #"{"title":"x"}"#))
        #expect(bare.month == nil && bare.white == nil && bare.code.isEmpty && bare.inviteDays == 0)
    }

    @Test func nothingOrGarbageIsNoProvider() {
        #expect(Provider(json: "") == nil)
        #expect(Provider(json: "not json") == nil)
        #expect(Provider(json: "{}") == nil)
    }

    @Test func blankColourIsBlue() throws {
        #expect(try #require(Provider(json: #"{"info_color":"","title":"x"}"#)).infoColor == "blue")
    }

    @Test func payLinkOnlyOnTheUSStorefront() {
        #expect(PayLink.allowed(countryCode: "USA"))
        #expect(!PayLink.allowed(countryCode: "RUS"))
        #expect(!PayLink.allowed(countryCode: nil))
    }

    /// Orden's red notices ("access ends, renew" with a "Renew" button; "buy +100 GB" with "Buy traffic"): where
    /// the button is withheld, the text would still call to buy, so the App Store build shows neither.
    @Test func supportChatFromTheAppCarriesTheMark() throws {
        let p = try #require(Provider(json: #"{"title":"x","support_url":"https://myorden.ru/support?start=help"}"#))
        #expect(p.supportURL?.absoluteString == "https://myorden.ru/support?start=help&from=ios")
        let other = URL(string: "https://example.com/help")!
        #expect(PayLink.fromApp(other) == other)
        let marked = URL(string: "https://myorden.ru/support?from=x")!
        #expect(PayLink.fromApp(marked) == marked)
        #expect(!PayLink.providerLinks)
    }

    @Test func accountDeletionReadsTheServer() {
        let d = { (s: String) in Data(s.utf8) }
        #expect(AccountDeletion.outcome(status: 200, body: d(#"{"ok":true}"#)) == .deleted)
        #expect(AccountDeletion.outcome(status: 404, body: d(#"{"error":"invalid code"}"#)) == .deleted)
        #expect(AccountDeletion.outcome(status: 404, body: d("Not Found")) == nil)
        #expect(AccountDeletion.outcome(status: 403, body: d(#"{"error":"not_app"}"#)) == .notFromApp)
        #expect(AccountDeletion.outcome(status: 400, body: d(#"{"error":"confirm"}"#)) == nil)
        #expect(AccountDeletion.outcome(status: 502, body: d("")) == nil)
    }

    @MainActor @Test func clearingForgetsTheCode() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("clear-\(UUID().uuidString).json")
        let c = CatalogueStore(file: file)
        c.save(source: "https://joinorden.com/hsub/ORDEN-ABCDE-12345", fetched: Fetched(ok: true, text: "t", paths: 1, title: "x"))
        #expect(c.present)
        c.clear()
        #expect(!c.present)
        #expect(!CatalogueStore(file: file).present)
    }

    @Test func aNoticeWithAWithheldButtonIsLeftOut() throws {
        let pitch = try #require(Provider(json: #"{"title":"x","info_text":"Renew","info_button_text":"Renew","info_button_url":"https://r"}"#))
        #expect(!PayLink.showsNotice(pitch, payLink: false))
        #expect(PayLink.showsNotice(pitch, payLink: true))
        let plain = try #require(Provider(json: #"{"title":"x","info_text":"Maintenance tonight"}"#))
        #expect(PayLink.showsNotice(plain, payLink: false))
        #expect(!PayLink.showsNotice(try #require(Provider(json: #"{"title":"x"}"#)), payLink: true))
    }

    @Test func daysLeftRoundsUpAndStopsAtZero() {
        #expect(Provider.daysLeft(expire: 100, now: 100) == 0)
        #expect(Provider.daysLeft(expire: 50, now: 100) == 0)
        #expect(Provider.daysLeft(expire: 101, now: 100) == 1)
        #expect(Provider.daysLeft(expire: 100 + 86_400, now: 100) == 1)
        #expect(Provider.daysLeft(expire: 100 + 86_401, now: 100) == 2)
    }

    @MainActor @Test func catalogueKeepsTheProvider() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("cat-\(UUID().uuidString).json")
        let store = CatalogueStore(file: file)
        store.save(source: "https://x/sub", fetched: Fetched(ok: true, text: "t", paths: 1, provider: #"{"title":"P"}"#))
        store.providerFetched(source: "https://x/sub", provider: #"{"title":"Q"}"#)
        #expect(CatalogueStore(file: file).entries.first?.provider == #"{"title":"Q"}"#)
    }
}
