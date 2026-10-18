#if ORDEN_CODE
import Testing

@testable import Farvater

struct JournalTests {
    private func path(_ id: String, leader: Bool = false, tripped: String = "", served: Int = 0, down: Int64 = 0) -> PathState {
        PathState(id: id, rail: "vision", server: "1.2.3.4", leader: leader, tripped: tripped, served: served, downBytes: down)
    }

    private func status(_ leader: String, _ paths: PathState...) -> CoreStatus { CoreStatus(leader: leader, paths: paths) }

    @Test func aSumCarriesTheSessionsCountsOnEveryNetwork() {
        var s = status("a", path("a", leader: true, served: 1))
        s.served = 40
        s.blocked = 3
        let e = JournalEvents.sum(s, durMs: 1_800_000)
        #expect(e["srv"] as? Int64 == 40)
        #expect(e["blk"] as? Int64 == 3)
        // A core that does not count them says nothing, rather than a zero that reads as "nothing got through".
        let old = JournalEvents.sum(status("a", path("a", leader: true)), durMs: 1_800_000)
        #expect(old["srv"] == nil && old["blk"] == nil)
        let parsed = CoreStatus(JSONObject(json: #"{"leader":"a","paths":[],"served":7,"blocked":2}"#))
        #expect(parsed.served == 7 && parsed.blocked == 2)
        #expect(CoreStatus(JSONObject(json: #"{"leader":"a","paths":[]}"#)).served == -1)
    }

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

    @Test func aSumPutsTheBusiestFirstNotTheCatalogueOrder() {
        var paths = (0..<20).map { path("p\($0)", served: 1) }
        paths.append(path("busy", served: 40, down: 9))
        let out = JournalEvents.sum(CoreStatus(leader: "p0", paths: paths), durMs: 1)["paths"] as? [[String: Any]] ?? []
        #expect(out.count == 16)
        #expect(out.contains { $0["id"] as? String == "busy" })
    }

    @Test func blocksAreCountedOncePerReceiptBySignature() {
        func r(_ at: Int64, _ p: String, _ sig: String) -> Receipt { Receipt(atMs: at, path: p, sig: sig) }
        var sigs: [String: [String: Int]] = [:]
        let first = [r(1, "a", "throttle"), r(2, "a", "blackhole"), r(3, "b", ""), r(4, "a", "throttle")]
        #expect(!JournalEvents.countSigs(first, after: 0, into: &sigs))
        JournalEvents.countSigs(first + [r(5, "b", "reset")], after: 4, into: &sigs)
        #expect(sigs["a"] == ["throttle": 2, "blackhole": 1])
        #expect(sigs["b"] == ["reset": 1])
        let s = status("a", path("a", leader: true, served: 1), path("b", served: 1))
        let out = JournalEvents.sum(s, durMs: 1, sigs: sigs, missed: 2)
        #expect(((out["paths"] as? [[String: Any]])?.first?["sigs"] as? [String: Int]) == ["throttle": 2, "blackhole": 1])
        #expect(out["missed"] as? Int == 2)
        // A full list whose oldest receipt is new: some fell out between two looks.
        let full = (10..<60).map { r(Int64($0), "a", "") }
        #expect(JournalEvents.countSigs(full, after: 5, into: &sigs))
    }

    @Test func aLeadChangeSaysWhyTheCoreMadeIt() {
        let core = #"[{"AtMs":5,"Act":"lead_init","Why":"start","Path":"x"},{"AtMs":20,"Act":"drop_sleep","Why":"","Path":"x"},"#
            + #"{"AtMs":30,"Act":"lead_trip","Why":"breaker: blackhole on leader","Path":"x"},{"AtMs":31,"Act":"lead_init","Why":"start: best by prior/memory","Path":"y"}]"#
        #expect(JournalEvents.leadWhy(core, sinceMs: 10) == "lead_trip x: breaker: blackhole on leader; lead_init y: start: best by prior/memory")
        #expect(JournalEvents.leadWhy("[]", sinceMs: 0).isEmpty)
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
