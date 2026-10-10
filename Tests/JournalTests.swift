#if ORDEN_CODE
import Testing

@testable import Farvater

struct JournalTests {
    private func path(_ id: String, leader: Bool = false, tripped: String = "", served: Int = 0, down: Int64 = 0) -> PathState {
        PathState(id: id, rail: "vision", server: "1.2.3.4", leader: leader, tripped: tripped, served: served, downBytes: down)
    }

    private func status(_ leader: String, _ paths: PathState...) -> CoreStatus { CoreStatus(leader: leader, paths: paths) }

    @Test func onlyOrdenLinksHaveAJournal() {
        #expect(JournalEvents.auth("https://joinorden.com/hsub/ORDEN-T3ST1-C0DE2")! == ("code", "ORDEN-T3ST1-C0DE2"))
        #expect(JournalEvents.auth(" https://myorden.ru/hsub/orden-t3st1-c0de2?x=1 ")! == ("code", "ORDEN-T3ST1-C0DE2"))
        #expect(
            JournalEvents.auth("https://myorden.ru/sub/00112233445566778899AABBCCDDEEFF")!
                == ("token", "00112233445566778899aabbccddeeff"))
        #expect(JournalEvents.auth("https://viporden.online/hsub/ORDEN-T3ST1-C0DE2")! == ("code", "ORDEN-T3ST1-C0DE2"))
        #expect(JournalEvents.auth("https://example.com/hsub/ORDEN-T3ST1-C0DE2") == nil)
        #expect(JournalEvents.auth("https://joinorden.com/hsub/not-a-code") == nil)
        #expect(JournalEvents.auth("vless://uuid@1.2.3.4:443#Orden-nl1") == nil)
    }

    /// Another provider's paths must not reach Orden: one catalogue that is not Orden's and there is no journal.
    @Test func everyCatalogueMustBeOrdens() {
        let orden = "https://myorden.ru/hsub/ORDEN-T3ST1-C0DE2"
        #expect(JournalEvents.auth([orden, "https://joinorden.com/hsub/ORDEN-AAAAA-BBBBB"])! == ("code", "ORDEN-T3ST1-C0DE2"))
        #expect(JournalEvents.auth([orden, "https://sub.example.com/s/abc"]) == nil)
        #expect(JournalEvents.auth([]) == nil)
    }

    @Test func whichWifiDoesNotLeaveThePhone() {
        #expect(JournalEvents.kind("wifi:0a1b2c3d") == "wifi")
        #expect(JournalEvents.kind("wifi") == "wifi")
        #expect(JournalEvents.kind("cell") == "cell")
    }

    @Test func aTripIsReportedOnceWhenItHappens() {
        let before = status("a", path("a", leader: true), path("b"))
        let now = status("a", path("a", leader: true), path("b", tripped: "reset"))
        let ev = JournalEvents.changes(before, now)
        #expect(ev.count == 1)
        #expect(ev[0]["ev"] as? String == "trip")
        #expect(ev[0]["path"] as? String == "b")
        #expect(ev[0]["sig"] as? String == "reset")
        #expect(JournalEvents.changes(now, now).isEmpty)
    }

    @Test func aNewLeaderCarriesWhatHappenedToTheOldOne() {
        let before = status("a", path("a", leader: true), path("b"))
        let now = status("b", path("a", tripped: "blackhole"), path("b", leader: true))
        let lead = JournalEvents.changes(before, now).first { $0["ev"] as? String == "lead" }
        #expect(lead?["from"] as? String == "a")
        #expect(lead?["to"] as? String == "b")
        #expect(lead?["sig"] as? String == "blackhole")
        // The core has no leader yet: nothing changed hands.
        #expect(!JournalEvents.changes(status(""), now).contains { $0["ev"] as? String == "lead" })
    }

    @Test func aSumHasOnlyPathsThatDidSomethingLeaderFirst() {
        let s = status("c", path("a", served: 3, down: 1000), path("b"), path("c", leader: true))
        let paths = JournalEvents.sum(s, durMs: 60_000)["paths"] as? [[String: Any]] ?? []
        #expect(paths.count == 2)
        #expect(paths.first?["id"] as? String == "c")
        #expect(paths.last?["id"] as? String == "a")
        #expect(paths.last?["down"] as? Int64 == 1000)
    }

    @Test func proofsSayHowTheyEnded() {
        let up = JournalEvents.up(Proof(ok: true, bytes: 262_144, ms: 1800, firstByteMs: 420, path: "Orden-nl1", rail: "vision"), attempt: 2)
        #expect(up["path"] as? String == "Orden-nl1")
        #expect(up["ms"] as? Int64 == 1800)
        #expect(up["try"] as? Int == 2)
        let fail = JournalEvents.fail(Proof(ms: 15_000, error: String(repeating: "x", count: 100)), attempt: 1)
        #expect((fail["err"] as? String)?.count == 48)
    }

    /// The journal's words are in the code, not in the string catalog (the App Store build has none of them).
    @Test func everyJournalWordIsThere() {
        for key in ["title", "what", "never", "where", "allow", "deny", "row_on", "row_off", "welcome"] { #expect(J(key) != key) }
    }
}
#endif
