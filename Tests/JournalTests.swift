#if ORDEN_CODE
import Foundation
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
        #expect(old["slp"] == nil && old["drop"] == nil)
    }

    @Test func aSumSaysAtWhatVolumeAPathsFlowsAndConnectionsEnded() {
        let s = CoreStatus(JSONObject(json: #"""
            {"leader":"a","paths":[
              {"id":"a","rail":"kilvater","leader":true,"served":9,"down_bytes":5000000,
               "vol":{"flow_reset":[0,0,0,0,1],"flow_stall":[0,0,2],"flow_ended":[5,3],"conn_dead":[0,0,0,0,0,1],"new_count":[7]}},
              {"id":"b","rail":"reality","served":1,"down_bytes":100,"vol":{"flow_ended":[0]}},
              {"id":"c","rail":"reality","served":1,"down_bytes":100}]}
            """#))
        #expect(s.paths[0].vol["flow_stall"] == [0, 0, 2])
        let paths = JournalEvents.sum(s, durMs: 1_800_000)["paths"] as? [[String: Any]] ?? []
        #expect(paths.count == 3)
        #expect(paths[0]["vol"] as? [String: [Int]] == ["fr": [0, 0, 0, 0, 1], "fs": [0, 0, 2], "fe": [5, 3], "cd": [0, 0, 0, 0, 0, 1]])
        // Nothing counted, or a core that does not count: no "vol" at all.
        #expect(paths[1]["vol"] == nil && paths[2]["vol"] == nil)
    }

    @Test func aSumSaysHowSoonAPathAnsweredAndHowFastItCarried() {
        let s = CoreStatus(JSONObject(json: #"""
            {"leader":"a","paths":[
              {"id":"a","rail":"xhttp","leader":true,"served":9,"down_bytes":5000000,"answer_ms":180,"answer_n":7,"goodput_bps":900000},
              {"id":"b","rail":"reality","served":1,"down_bytes":100}]}
            """#))
        let paths = JournalEvents.sum(s, durMs: 1_800_000)["paths"] as? [[String: Any]] ?? []
        #expect(paths[0]["ans"] as? Int64 == 180 && paths[0]["an"] as? Int == 7 && paths[0]["bps"] as? Int64 == 900_000)
        // Nothing answered, or a core that does not say: no zero that reads as "answered at once".
        #expect(paths[1]["ans"] == nil && paths[1]["an"] == nil && paths[1]["bps"] == nil)
    }

    @Test func aSumCarriesTheFlowsSleptThroughAndTheDropsByWhy() {
        let s = CoreStatus(JSONObject(json: #"{"leader":"a","paths":[],"served":7,"blocked":2,"slept":5,"drops":{"sleep":5,"blocked":0,"netchange":1}}"#))
        #expect(s.slept == 5 && s.drops["sleep"] == 5)
        let e = JournalEvents.sum(s, durMs: 1_800_000)
        #expect(e["slp"] as? Int64 == 5)
        #expect(e["drop"] as? [String: Int64] == ["sleep": 5, "netchange": 1])
    }

    @Test func aSumKeepsKilbondLegsAndTheWhiteZone() {
        let s = CoreStatus(JSONObject(json: #"""
            {"leader":"a","white":true,"vk_open":true,"paths":[
              {"id":"a","rail":"kilbond","leader":true,"served":3,"down_bytes":9000,
               "bond":[{"leg":"bcdn","d":9000},{"leg":"bvk","d":1600,"drop":1,"back":1}]},
              {"id":"b","rail":"reality","served":1,"down_bytes":100}]}
            """#))
        let e = JournalEvents.sum(s, durMs: 1_800_000)
        #expect(e["white"] as? Int == 1 && e["vko"] as? Int == 1)
        let paths = e["paths"] as? [[String: Any]] ?? []
        let bond = paths[0]["bond"] as? [[String: Any]] ?? []
        #expect(bond.count == 2 && bond[1]["leg"] as? String == "bvk" && bond[1]["back"] as? Int64 == 1)
        #expect(bond[0]["drop"] == nil)
        #expect(paths[1]["bond"] == nil)
        // An older core says none of it.
        let old = JournalEvents.sum(CoreStatus(JSONObject(json: #"{"leader":"a","paths":[{"id":"a","leader":true,"served":1}]}"#)), durMs: 1)
        #expect(old["white"] == nil && old["vko"] == nil && (old["paths"] as? [[String: Any]])?[0]["bond"] == nil)
    }

    @Test func aSumCarriesTheExtensionsMemoryWhenGiven() {
        let s = status("a", path("a", leader: true, served: 1))
        #expect(JournalEvents.sum(s, durMs: 1)["mem"] == nil)
        #expect(JournalEvents.sum(s, durMs: 1, mem: [:])["mem"] == nil)
        let mem: [String: Int64] = ["fp": 31_200, "peak": 48_900, "go": 20_000, "peak_go": 37_000]
        #expect(JournalEvents.sum(s, durMs: 1, mem: mem)["mem"] as? [String: Int64] == mem)
    }

    @Test func memHighNamesTheLeaderItsRailAndTheFlowsWithTheMemory() {
        var s = status("a", path("a", leader: true, served: 1), path("b"))
        s.flows = 9
        let mem: [String: Any] = ["fp": 43_100, "go": 36_000, "heap": 30_000, "stacks": 900, "gr": 140, "valve": 2]
        let e = JournalEvents.memHigh(mem, s)
        #expect(e["ev"] as? String == "memhi")
        #expect(e["path"] as? String == "a" && e["rail"] as? String == s.paths[0].rail)
        #expect(e["flows"] as? Int64 == 9)
        #expect((e["mem"] as? [String: Any])?["gr"] as? Int == 140)
        #expect(JournalEvents.memHigh(mem, status(""))["path"] == nil)
    }

    @Test func aCatalogueEventSaysWhyHowManyPathsAndTheRefusal() {
        let e = JournalEvents.catalogue(why: "timer", paths: 42, err: "")
        #expect(e["ev"] as? String == "cat" && e["why"] as? String == "timer" && e["flows"] as? Int == 42)
        #expect(e["err"] == nil)
        let refused = JournalEvents.catalogue(why: "net", paths: 0, err: "restricted network: try later" + String(repeating: "x", count: 200))
        #expect((refused["err"] as? String)?.count == 120)
    }

    @Test func aLostTunnelIsTheErrorIOSKeptWithNamesMasked() {
        let under = NSError(domain: "NEVPNConnectionErrorDomain", code: 12, userInfo: [NSLocalizedDescriptionKey: "plugin at 10.0.0.1 died"])
        let e = JournalEvents.lost(
            NSError(
                domain: "NEVPNErrorDomain", code: 5,
                userInfo: [NSLocalizedDescriptionKey: "The VPN session failed at vpn.example.com", NSUnderlyingErrorKey: under]))
        #expect(e["ev"] as? String == "lost")
        #expect(e["err"] as? String == "NEVPN 5")
        #expect(e["under"] as? String == "NEVPNConnection 12")
        #expect(e["msg"] as? String == "The VPN session failed at <name>")
        let bare = JournalEvents.lost(NSError(domain: "X", code: 1))
        #expect(bare["msg"] == nil && bare["under"] == nil && bare["err"] as? String == "X 1")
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
        var paths = (0..<40).map { path("p\($0)", served: 1) }
        paths.append(path("busy", served: 40, down: 9))
        let out = JournalEvents.sum(CoreStatus(leader: "p0", paths: paths), durMs: 1)["paths"] as? [[String: Any]] ?? []
        #expect(out.count == JournalEvents.sumPaths)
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
        let fail = JournalEvents.fail(Proof(ms: 15_000, error: String(repeating: "x", count: 200)), attempt: 1)
        #expect((fail["err"] as? String)?.count == 120)
        let probe = JournalEvents.fail(Proof(ms: 15_000, error: #"Get "https://speed.cloudflare.com/__down?bytes=262144": context deadline exceeded"#), attempt: 1)
        #expect(probe["err"] as? String == "context deadline exceeded")
    }

    /// The journal's words are in the code, not in the string catalog (the App Store build has none of them).
    private let goPanic = """
        panic: runtime error: invalid memory address or nil pointer dereference [recovered]
        [signal SIGSEGV: segmentation violation code=0x1 addr=0x18 pc=0x7b1c2d]

        goroutine 412 gp=0x40001a2c40 m=7 mp=0x4000500808 [running]:
        panic({0x8a2b40?, 0x10f5e60?})
        \truntime/panic.go:860 +0x12c
        runtime.panicmem(...)
        \truntime/panic.go:262
        runtime.sigpanic()
        \truntime/signal_unix.go:925 +0x36c
        github.com/tsyrenov1987/farvater-core/switchboard.(*flow).serve(0x4000b8e000, {0x9c1e28, 0x4000a10000})
        \tgithub.com/tsyrenov1987/farvater-core/switchboard/flow.go:188 +0x2a4
        golang.org/x/net/http2.(*ClientConn).roundTrip(0x4000c00000, 0x4000d00000, 0x0)
        \tgolang.org/x/net@v0.40.0/http2/transport.go:1301 +0x1c
        created by github.com/tsyrenov1987/farvater-core/switchboard.(*Switchboard).handle in goroutine 88
        \tgithub.com/tsyrenov1987/farvater-core/switchboard/switchboard.go:612 +0x88

        goroutine 1 gp=0x40000021c0 m=nil [select, 3 minutes]:
        github.com/tsyrenov1987/farvater-core/mobile.Start(...)
        \tgithub.com/tsyrenov1987/farvater-core/mobile/mobile.go:140 +0x10
        """

    @Test func aGoPanicGivesItsLineAndTheDyingGoroutinesFunctions() throws {
        let p = try #require(JournalEvents.goPanic(goPanic, at: 1_792_000_000))
        #expect(p["ev"] as? String == "panic")
        #expect(p["msg"] as? String == "panic: runtime error: invalid memory address or nil pointer dereference [recovered]")
        #expect(p["at"] as? Int64 == 1_792_000_000)
        let trace = try #require(p["trace"] as? [String])
        #expect(trace == [
            "switchboard.(*flow).serve flow.go:188",
            "golang.org/x/net/http2.(*ClientConn).roundTrip transport.go:1301",
            "by switchboard.(*Switchboard).handle switchboard.go:612",
        ])
        #expect(!"\(p)".contains("0x4000b8e000"))
        #expect(!trace.contains { $0.contains("mobile.Start") })  // another goroutine
    }

    @Test func aFatalErrorIsAPanicToo() {
        let text = "fatal error: concurrent map writes\n\ngoroutine 9 [running]:\ninternal/runtime/maps.fatal({0x1, 0x2})\n\truntime/panic.go:1046 +0x20\ngithub.com/tsyrenov1987/farvater-core/brain.(*Brain).Observe(0x40)\n\tgithub.com/tsyrenov1987/farvater-core/brain/brain.go:790 +0x40\n"
        let p = JournalEvents.goPanic(text, at: 0)
        #expect(p?["msg"] as? String == "fatal error: concurrent map writes")
        #expect((p?["trace"] as? [String])?.first == "brain.(*Brain).Observe brain.go:790")
        #expect(JournalEvents.goPanic("", at: 0) == nil)
        #expect(JournalEvents.goPanic("hello\nworld", at: 0) == nil)
    }

    @Test func addressesAndNamesInAPanicAreMasked() {
        #expect(
            JournalEvents.mask("panic: dial tcp 203.0.113.7:443: connect to speed.cloudflare.com failed, [2001:db8::1]:8443")
                == "panic: dial tcp <ip>:443: connect to <name> failed, [<ip>]:8443")
        #expect(JournalEvents.mask("at 12:30:45 in flow.go") == "at 12:30:45 in flow.go")
    }

    @Test func everyJournalWordIsThere() {
        for key in ["title", "what", "never", "where", "allow", "deny", "row_on", "row_off", "welcome"] { #expect(J(key) != key) }
    }
}
#endif
