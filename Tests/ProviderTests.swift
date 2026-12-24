import Engine
import Foundation
import Testing

@testable import Farvater

/// The provider's account details, as the core hands them over from the subscription's headers.
struct ProviderTests {
    @Test func readsTheCoreKeys() throws {
        let p = try #require(
            Provider(
                json: #"{"title":"Orden","upload":5,"download":10,"total":100,"expire":1700000000,"support_url":"https://s"}"#
            ))
        #expect(p.title == "Orden")
        #expect(p.used == 15)
        #expect(p.total == 100)
        #expect(p.expire == 1_700_000_000)
        #expect(p.supportURL?.absoluteString == "https://s")
    }

    @Test func readsTheAccountNumbers() throws {
        let p = try #require(
            Provider(
                json: #"{"title":"Orden","code":"ORDEN-AB12C-DE34F","month":{"used":42,"cap":300,"spent":true},"white":{"used":7,"cap":0}}"#
            ))
        #expect(p.code == "ORDEN-AB12C-DE34F")
        #expect(p.month == Provider.Allowance(used: 42, cap: 300, spent: true))
        #expect(p.white == Provider.Allowance(used: 7, cap: 0, spent: false))
        let bare = try #require(Provider(json: #"{"title":"x"}"#))
        #expect(bare.month == nil && bare.white == nil && bare.code.isEmpty)
    }

    /// 24 December 2026, 04:05 UTC.
    private let now: Int64 = 1_798_085_100

    @Test func theTermIsOneFigure() throws {
        let day: Int64 = 86_400
        func term(_ expire: Int64) throws -> Provider.Term { try #require(Provider(json: #"{"title":"x","expire":\#(expire)}"#)).term(now: now) }
        #expect(try term(0) == .forever)
        #expect(try term(now) == .ended)
        #expect(try term(now - day) == .ended)
        // The last hours still count as a day.
        #expect(try term(now + 60) == .days(1))
        #expect(try term(now + 23 * day) == .days(23))
        #expect(try term(now + 729 * day) == .days(729))
        #expect(try term(now + 730 * day) == .years(2))
        #expect(try term(now + 3650 * day) == .years(10))
        // Red from three days on.
        #expect(Provider.Term.days(3).urgent && !Provider.Term.days(4).urgent && Provider.Term.ended.urgent && !Provider.Term.forever.urgent)
    }

    @Test func anEndNoCalendarHoldsIsNone() throws {
        func expire(_ e: Int64) throws -> Int64 { try #require(Provider(json: #"{"title":"x","expire":\#(e)}"#)).expire }
        #expect(try expire(.max) == 0)
        #expect(try expire(253_402_300_800) == 0)
        #expect(try expire(253_402_300_799) == 253_402_300_799)
    }

    @Test func aNewMonthStartsTheCountsAgain() throws {
        let p = try #require(
            Provider(json: #"{"title":"x","month":{"used":300,"cap":300,"spent":true},"white":{"used":5,"cap":20,"spent":true}}"#))
        // 31 December: still this month's. 2 January: a new one.
        #expect(p.at(now + 7 * 86_400, asOf: now) == p)
        let after = p.at(now + 9 * 86_400, asOf: now)
        #expect(after.month == Provider.Allowance(used: 0, cap: 300, spent: false))
        #expect(after.white == Provider.Allowance(used: 0, cap: 20, spent: false))
        // A clock set back changes nothing.
        #expect(p.at(now - 40 * 86_400, asOf: now) == p)
    }

    @Test func whatIsLeftOfACap() {
        let a = Provider.Allowance(used: 38, cap: 300, spent: false)
        #expect(a.left == 262 && abs(a.share - 262.0 / 300) < 1e-9 && !a.low)
        #expect(Provider.Allowance(used: 270, cap: 300, spent: false).low)
        // Over the cap, or the provider says it is reached: nothing is left.
        #expect(Provider.Allowance(used: 310, cap: 300, spent: false).left == 0)
        #expect(Provider.Allowance(used: 299, cap: 300, spent: true).left == 0)
        // No cap: nothing runs out.
        let free = Provider.Allowance(used: 38, cap: 0, spent: false)
        #expect(free.share == 0 && !free.low)
    }

    @Test func theMonthOutranksTheWholePlan() throws {
        let month = try #require(Provider(json: #"{"title":"x","download":5,"total":10,"month":{"used":1,"cap":300}}"#))
        #expect(month.traffic == Provider.Allowance(used: 1, cap: 300, spent: false))
        let plan = try #require(Provider(json: #"{"title":"x","upload":4,"download":6,"total":10}"#))
        #expect(plan.traffic == Provider.Allowance(used: 10, cap: 10, spent: true))
        let none = try #require(Provider(json: #"{"title":"x","download":5}"#))
        #expect(none.traffic == Provider.Allowance(used: 5, cap: 0, spent: false))
    }

    @Test func theCountStartsAgainOnTheFirstByUTC() {
        // 1 January 2027 is day 20 819.
        #expect(Provider.nextReset(now: now) == 20_819)
        #expect(Provider.nextReset(now: 20_819 * 86_400 - 1) == 20_819)
        #expect(Provider.nextReset(now: 20_819 * 86_400) == 20_850)
    }

    @Test func aSpentCapIsSaidWithItsDay() throws {
        let day = Fmt.day(20_819, "dMMMM")
        func note(_ json: String) throws -> String? { try #require(Provider(json: json)).spentNote(now: now) }
        #expect(try note(#"{"title":"x","month":{"used":1,"cap":300},"white":{"used":1,"cap":10}}"#) == nil)
        #expect(try note(#"{"title":"x","month":{"used":300,"cap":300,"spent":true}}"#) == L("account_month_spent", day))
        #expect(try note(#"{"title":"x","month":{"used":1,"cap":300},"white":{"used":10,"cap":10,"spent":true}}"#) == L("account_white_spent", day))
    }

    @Test func aDateNamesItsYearOnlyWhenItIsInDoubt() {
        // Late in December the next month is another year, and nobody takes it for the last one.
        #expect(!Fmt.date(now + 40 * 86_400, now: now).contains("2027"))
        #expect(Fmt.date(now + 400 * 86_400, now: now).contains("2028"))
        #expect(Fmt.date(now - 400 * 86_400, now: now).contains("2025"))
    }

    @Test func nothingOrGarbageIsNoProvider() {
        #expect(Provider(json: "") == nil)
        #expect(Provider(json: "not json") == nil)
        #expect(Provider(json: "{}") == nil)
    }

    @Test func supportChatFromTheAppCarriesTheMark() throws {
        let p = try #require(Provider(json: #"{"title":"x","support_url":"https://myorden.ru/support?start=help"}"#))
        #expect(p.supportURL?.absoluteString == "https://myorden.ru/support?start=help&from=ios")
        let other = URL(string: "https://example.com/help")!
        #expect(SupportLink.fromApp(other) == other)
        let marked = URL(string: "https://myorden.ru/support?from=x")!
        #expect(SupportLink.fromApp(marked) == marked)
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

    /// Orden's notices call to renew and to buy traffic outside the App Store, by their text alone: the engine reads them,
    /// the app never gets them.
    @Test func theServersWordsNeverReachTheApp() {
        var a = Engine.Account()
        (a.title, a.info, a.infoColour, a.infoLink) = ("x", "Renew", "red", "https://r")
        let handed = Core.provider(a)
        #expect(handed["title"] as? String == "x")
        #expect(!handed.keys.contains { $0.hasPrefix("info") } && !handed.values.contains { $0 as? String == "Renew" })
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

    /// Builds up to 117 kept no time of the account's own: the catalogue's stands for it, or the counts would read as unused.
    @MainActor @Test func anOlderBuildsAccountKeepsItsTime() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("cat-\(UUID().uuidString).json")
        try Data(#"{"catalogues":[{"source":"https://x/sub","saved":"t","title":"P","paths":1,"updated_ms":5000,"provider":"{}"}]}"#.utf8).write(to: file)
        #expect(CatalogueStore(file: file).entries.first?.providerMs == 5000)
    }
}
