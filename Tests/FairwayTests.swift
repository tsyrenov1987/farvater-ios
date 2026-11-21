import Foundation
import Testing

@testable import Farvater

/// The same cases as the Android app's FairwayModelTest: both apps draw the same chart from the same status.
struct FairwayModelTests {
    private func path(
        _ id: String, leader: Bool = false, tripped: String = "", left: Int64 = 0, rail: String = "reality",
        receipts: Int = 3, deliv: Double = 0.5, down: Int64 = 0, up: Int64 = 0, asleep: Bool = false, served: Int = 2
    ) -> PathState {
        PathState(
            id: id, rail: rail, server: "198.51.100.7:443", leader: leader, delivMean: deliv, receipts: receipts,
            p90FirstByteMs: 500, tripped: tripped, trippedLeftMs: left, served: served, blocked: 1, asleep: asleep, upBytes: up,
            downBytes: down)
    }

    private func receipt(
        _ path: String, at: Int64, down: Int64 = 4096, fb: Int64 = 300, sig: String = "", explore: Bool = false
    ) -> Receipt {
        Receipt(
            atMs: at, path: path, end: "remote_fin", wireMs: 40, firstByteMs: fb, up: 512, down: down, durMs: 900,
            dst: "a.example", explore: explore, sig: sig)
    }

    private func status(_ paths: [PathState], _ recent: [Receipt] = []) -> CoreStatus {
        CoreStatus(leader: "", flows: 0, paths: paths, recent: recent)
    }

    @Test func ratesComeFromTheCoresCounters() {
        let m = FairwayModel()
        m.update(status([path("a", leader: true, down: 1_000, up: 100)]), nowMs: 10_000)
        #expect(m.down("a", nowMs: 10_000) == 0)  // one reading is no rate
        m.update(status([path("a", leader: true, down: 201_000, up: 4_100)]), nowMs: 12_000)
        #expect(abs(m.down("a", nowMs: 12_000) - 100_000) < 1e-6)
        #expect(abs(m.up("a", nowMs: 12_000) - 2_000) < 1e-6)
        // No newer status: the screen got none because nothing changed, so the rate fades out.
        #expect(abs(m.down("a", nowMs: 12_000 + FairwayModel.quietMs) - 100_000) < 1e-6)
        #expect(m.down("a", nowMs: 12_000 + FairwayModel.quietMs + 3_000) < 5_000)
        // The core started over: its counters went down, which is no reading of bytes.
        m.update(status([path("a", leader: true, down: 500)]), nowMs: 14_000)
        #expect(m.down("a", nowMs: 14_000) == 0)
        m.update(status([path("a", leader: true, down: 2_548)]), nowMs: 16_000)
        #expect(abs(m.down("a", nowMs: 16_000) - 1_024) < 1e-6)
    }

    @Test func totalsCountEveryPathTheCoreStillRuns() {
        let m = FairwayModel(standby: 0)
        m.update(status([path("a", leader: true), path("b"), path("c")]), nowMs: 1_000)
        m.update(
            status([path("a", leader: true, down: 4_000), path("b", down: 2_000), path("c", down: 2_000, up: 1_000)]),
            nowMs: 2_000)
        #expect(abs(m.downTotal(nowMs: 2_000) - 8_000) < 1e-6)  // b and c have no fairway and still count
        #expect(abs(m.upTotal(nowMs: 2_000) - 1_000) < 1e-6)
        // A new catalogue without c: its last rate no longer counts.
        m.update(status([path("a", leader: true, down: 4_000), path("b", down: 2_000)]), nowMs: 3_000)
        #expect(m.downTotal(nowMs: 3_000) == 0)
    }

    @Test func receiptsFiledBeforeTheChartOpenedAreNotNews() {
        let m = FairwayModel()
        let old = [receipt("a", at: 1_000), receipt("a", at: 2_000)]
        #expect(m.update(status([path("a", leader: true)], old), nowMs: 3_000).isEmpty)
        let fresh = receipt("a", at: 4_000, down: 9_000)
        #expect(
            m.update(status([path("a", leader: true)], old + [fresh]), nowMs: 5_000)
                == [Voyage(path: "a", kind: .delivered, bytes: 9_000, atMs: 4_000)])
        // The same receipts again: nothing new.
        #expect(m.update(status([path("a", leader: true)], old + [fresh]), nowMs: 7_000).isEmpty)
        // A second flow filed in the same millisecond as the last one is still news, once.
        let twin = receipt("a", at: 4_000, down: 7_000)
        #expect(m.update(status([path("a", leader: true)], old + [fresh, twin]), nowMs: 9_000).count == 1)
        #expect(m.update(status([path("a", leader: true)], old + [fresh, twin]), nowMs: 11_000).isEmpty)
    }

    @Test func aChartOpenedBeforeAnyReceiptTellsTheFirstOnes() {
        let m = FairwayModel()
        m.update(status([path("a", leader: true)]), nowMs: 1_000)
        #expect(m.update(status([path("a", leader: true)], [receipt("a", at: 1_500)]), nowMs: 3_000).count == 1)
    }

    @Test func voyagesFollowTheReceipts() {
        let m = FairwayModel()
        m.update(status([path("a", leader: true), path("b")]), nowMs: 1_000)
        let v = m.update(
            status(
                [path("a", leader: true), path("b")],
                [
                    receipt("a", at: 2_400, down: 50_000),
                    receipt("b", at: 2_100, down: 3_000, explore: true),
                    receipt("a", at: 2_200, down: 0, fb: -1),  // closed before any answer
                    receipt("b", at: 2_300, down: 0, fb: -1, sig: "handshake"),
                ]),
            nowMs: 3_000)
        #expect(
            v == [
                Voyage(path: "b", kind: .survey, bytes: 3_000, atMs: 2_100),
                Voyage(path: "b", kind: .blocked, bytes: 0, atMs: 2_300),
                Voyage(path: "a", kind: .delivered, bytes: 50_000, atMs: 2_400),
            ])
    }

    @Test func leaderSailsBetweenTheStandbyWithBlockedAboveAndCallsBelow() {
        let m = FairwayModel()
        let paths = [
            path("r1", deliv: 0.9), path("t1", tripped: "reset", left: 10_000), path("r2", deliv: 0.8),
            path("lead", leader: true), path("r3", deliv: 0.7), path("t2", tripped: "handshake", left: 50_000),
            path("r4", deliv: 0.6), path("r5", deliv: 0.1), path("t3", tripped: "blackhole", left: 30_000),
            path("wb", rail: FairwayModel.hosted, asleep: true), path("r6", receipts: 0, deliv: 0),
        ]
        m.update(status(paths), nowMs: 1_000)
        #expect(m.lanes.map(\.id) == ["t2", "t3", "r1", "r2", "lead", "r3", "r4", "wb"])
        #expect(m.lanes.map(\.kind) == [.blocked, .blocked, .standby, .standby, .leader, .standby, .standby, .cable])
        #expect(m.hidden == 3)
        #expect(m.lanes.last?.asleep == true)
        #expect(m.lanes.first { $0.id == "lead" }?.number == 4)
    }

    @Test func aBusyPathGetsAFairwayAndKeepsItUntilABusierOneNeedsThePlace() {
        let m = FairwayModel(standby: 2)
        let quiet = [path("lead", leader: true), path("r1", deliv: 0.9), path("r2", deliv: 0.8), path("r3", deliv: 0.1)]
        func standby() -> Set<String> { Set(m.lanes.filter { $0.kind == .standby }.map(\.id)) }
        m.update(status(quiet), nowMs: 1_000)
        #expect(standby() == ["r1", "r2"])
        // r3 scouted: its survey gets drawn on a fairway of its own.
        m.update(status(quiet, [receipt("r3", at: 1_500, explore: true)]), nowMs: 3_000)
        let scouted = standby()
        #expect(scouted.contains("r3"))
        // Quiet again: nothing busier wants the place, so the chart does not reshuffle.
        m.update(status(quiet, [receipt("r3", at: 1_500, explore: true)]), nowMs: 5_000)
        #expect(standby() == scouted)
    }

    @Test func soundingsAreWhatTheCoreMeasuredNotItsGuess() {
        let m = FairwayModel()
        m.update(status([path("a", leader: true, served: 4), path("b", served: 5)]), nowMs: 0)
        #expect(m.lanes.sorted { $0.id < $1.id }.map(\.soundingMs) == [0, 500])
    }

    @Test func dotsGrowWithTheBytesAndStayCapped() {
        #expect(FairwayModel.dotsPerSecond(500) == 0)
        #expect(abs(FairwayModel.dotsPerSecond(1024) - 1) < 1e-9)
        #expect(FairwayModel.dotsPerSecond(100_000) > FairwayModel.dotsPerSecond(10_000))
        #expect(FairwayModel.dotsPerSecond(1e9) == 24)
    }
}

/// The chart slows its frames only when nothing but the tide moves (аудит 21.11), as on Android.
struct FairwayFramesTests {
    private func path(_ id: String, leader: Bool = false, down: Int64 = 0) -> PathState {
        PathState(
            id: id, rail: "reality", server: "198.51.100.7:443", leader: leader, delivMean: 0.5, receipts: 3,
            p90FirstByteMs: 500, tripped: "", trippedLeftMs: 0, served: 2, blocked: 1, asleep: false, upBytes: 0,
            downBytes: down)
    }

    private func status(_ paths: PathState...) -> CoreStatus { CoreStatus(leader: "", flows: 0, paths: paths, recent: []) }

    /// Steps the chart for `seconds` at 30 frames a second; returns the last frame's time.
    private func run(_ f: Fairway, from: Double, seconds: Int) -> Double {
        var t = from
        for _ in 0..<(seconds * 30) {
            t += 1.0 / 30
            f.step(t)
        }
        return t
    }

    @Test func aSettledChartWithoutTrafficIsStill() {
        let f = Fairway()
        f.show(sea: .on, still: false)
        f.feed(status(path("a", leader: true), path("b")), now: 1)
        f.step(1.01)
        #expect(f.moving)  // the fairways fade in
        _ = run(f, from: 1.01, seconds: 10)
        #expect(!f.moving)
    }

    @Test func trafficWakesTheChart() {
        let f = Fairway()
        f.show(sea: .on, still: false)
        f.feed(status(path("a", leader: true), path("b")), now: 1)
        let t = run(f, from: 1, seconds: 5)
        #expect(!f.moving)
        Thread.sleep(forTimeInterval: 0.01)  // the model reads rates between statuses a few ms apart at least
        f.feed(status(path("a", leader: true, down: 400 * 1024), path("b")), now: t)
        _ = run(f, from: t, seconds: 1)
        #expect(f.moving)
    }

    @Test func aDuplicateFrameKeepsWhatTheLastStepSaid() {
        let f = Fairway()
        f.show(sea: .on, still: false)
        f.feed(status(path("a", leader: true)), now: 1)
        let t = run(f, from: 1, seconds: 5)
        #expect(!f.moving)
        f.step(t)  // a second chart asks for the same frame
        #expect(!f.moving)
    }
}
