import Foundation

/// What a fairway on the live chart stands for.
enum LaneKind { case leader, standby, blocked, cable }

/// One fairway on the live chart, from the device out to a path's exit.
struct Lane: Equatable {
    var id: String
    var kind: LaneKind
    var rail: String
    /// The catalogue's name for the path; nil when it gave only the address (the chart then says "Path N").
    var label: String?
    /// The path's place in the catalogue, from 1.
    var number: Int
    /// The path's p90 first byte, written on the chart as a sounding; 0 while the core still guesses it.
    var soundingMs: Int64
    /// How long the breaker still avoids the path (blocked).
    var trippedLeftMs: Int64
    /// A hosted path (cable) whose call is down.
    var asleep: Bool
}

/// A flow that delivered comes in to the harbour; a scouting flow goes out and back; a blocked one stops at the danger mark.
enum VoyageKind { case delivered, survey, blocked }

/// One flow the core filed a receipt for since the last status: a vessel on its path's fairway.
struct Voyage: Equatable {
    var path: String
    var kind: VoyageKind
    var bytes: Int64
    var atMs: Int64
}

/// The live chart's model: which paths get a fairway, how many bytes a second each carries, and which flows ended
/// since the last status. Nothing but what the core reports: the rates come from its per-path byte counters, the
/// voyages from its receipts. The Android app has the same model, with the same tests.
final class FairwayModel {
    /// A little over the screen's 2 s poll.
    static let quietMs: Int64 = 3_000

    /// The rail of a path the app runs as a call (olcRTC): drawn as a submarine cable.
    static let hosted = "olcrtc"

    /// First bytes the core needs before its p90 is a measure: until then it reports a 1200 ms guess.
    static let measured = 5

    /// Dots a second for a fairway carrying `bytesPerSec`: none when idle, more as it carries more, capped.
    static func dotsPerSecond(_ bytesPerSec: Double) -> Double {
        bytesPerSec < 1024 ? 0 : min(24, 1 + 2 * log2(bytesPerSec / 1024))
    }

    private(set) var lanes: [Lane] = []

    /// Paths the switchboard runs that got no fairway.
    private(set) var hidden = 0

    private struct Count {
        var down: Int64, up: Int64, atMs: Int64
        var downRate: Double, upRate: Double
    }

    private let standby: Int, blocked: Int, cables: Int
    private var counts: [String: Count] = [:]
    private var updatedMs: Int64 = 0
    private var started = false
    private var seenMs = Int64.min  // receipts filed up to here are told
    private var seenAtEdge: [Receipt] = []

    init(standby: Int = 4, blocked: Int = 2, cables: Int = 2) {
        self.standby = standby
        self.blocked = blocked
        self.cables = cables
    }

    /// Bytes a second the path delivered between the last two statuses.
    func down(_ id: String, nowMs: Int64) -> Double { fade(counts[id]?.downRate ?? 0, nowMs) }

    /// Bytes a second the path sent out between the last two statuses.
    func up(_ id: String, nowMs: Int64) -> Double { fade(counts[id]?.upRate ?? 0, nowMs) }

    /// Bytes a second all the paths delivered together, those without a fairway included.
    func downTotal(nowMs: Int64) -> Double { counts.values.reduce(0) { $0 + fade($1.downRate, nowMs) } }

    func upTotal(nowMs: Int64) -> Double { counts.values.reduce(0) { $0 + fade($1.upRate, nowMs) } }

    /// The screen hands over only a status that changed, so a quiet spell means no bytes: past `quietMs` a rate fades out.
    private func fade(_ rate: Double, _ nowMs: Int64) -> Double {
        let quiet = nowMs - updatedMs - Self.quietMs
        return quiet <= 0 ? rate : rate * exp(-Double(quiet) / 1000)
    }

    /// Takes a new status; returns the flows that ended since the last one, oldest first.
    @discardableResult
    func update(_ status: CoreStatus, nowMs: Int64) -> [Voyage] {
        let ids = Set(status.paths.map(\.id))
        counts = counts.filter { ids.contains($0.key) }
        for p in status.paths {
            let c = counts[p.id]
            if let c, nowMs <= c.atMs { continue }
            if let c, p.downBytes >= c.down, p.upBytes >= c.up {
                let s = Double(nowMs - c.atMs) / 1000
                counts[p.id] = Count(
                    down: p.downBytes, up: p.upBytes, atMs: nowMs,
                    downRate: Double(p.downBytes - c.down) / s, upRate: Double(p.upBytes - c.up) / s)
            } else {  // first sight, or the counters started over
                counts[p.id] = Count(down: p.downBytes, up: p.upBytes, atMs: nowMs, downRate: 0, upRate: 0)
            }
        }
        updatedMs = nowMs
        let voyages = voyages(status.recent)
        lanes = pick(status, busy: Set(voyages.map(\.path)), nowMs: nowMs)
        hidden = status.paths.count - lanes.count
        return voyages
    }

    private func voyages(_ recent: [Receipt]) -> [Voyage] {
        let fresh = recent.filter { $0.atMs > seenMs || ($0.atMs == seenMs && !seenAtEdge.contains($0)) }
        if let newest = recent.map(\.atMs).max(), newest > seenMs {
            seenMs = newest
            seenAtEdge = recent.filter { $0.atMs == newest }
        } else {
            seenAtEdge += fresh
        }
        guard started else {  // what was filed before the chart opened is history, not news
            started = true
            return []
        }
        return fresh.sorted { $0.atMs < $1.atMs }.compactMap { r in
            let kind: VoyageKind
            if !r.sig.isEmpty {
                kind = .blocked
            } else if r.firstByteMs < 0 || r.down <= 0 {
                return nil  // closed before any answer: nothing travelled
            } else {
                kind = r.explore ? .survey : .delivered
            }
            return Voyage(path: r.path, kind: kind, bytes: r.down, atMs: r.atMs)
        }
    }

    /// Top to bottom: blocked paths, half the standby, the leader, the other half, then the hosted paths' calls. A
    /// path that carries bytes or just ended a flow gets a standby fairway first; one already on the chart keeps it
    /// until a busier path needs the place. Within a group the catalogue's order.
    private func pick(_ status: CoreStatus, busy: Set<String>, nowMs: Int64) -> [Lane] {
        var index: [String: Int] = [:]
        for (i, p) in status.paths.enumerated() where index[p.id] == nil { index[p.id] = i }
        let shown = Set(lanes.map(\.id))
        let leader = status.paths.first(where: \.leader)
        let others = status.paths.filter { $0.id != leader?.id }
        let calls = others.filter { $0.rail == Self.hosted }
        let rest = others.filter { $0.rail != Self.hosted }
        func flag(_ b: Bool) -> Int { b ? 1 : 0 }
        let benched = rest.filter { !$0.tripped.isEmpty }
            .sorted { (flag(shown.contains($0.id)), $0.trippedLeftMs) > (flag(shown.contains($1.id)), $1.trippedLeftMs) }
            .prefix(blocked)
        func moving(_ p: PathState) -> Bool {
            busy.contains(p.id) || down(p.id, nowMs: nowMs) > 0 || up(p.id, nowMs: nowMs) > 0
        }
        let reserve = rest.filter { $0.tripped.isEmpty }
            .sorted {
                (flag(moving($0)), flag(shown.contains($0.id)), flag($0.receipts > 0), $0.delivMean)
                    > (flag(moving($1)), flag(shown.contains($1.id)), flag($1.receipts > 0), $1.delivMean)
            }
            .prefix(standby)
            .sorted { index[$0.id]! < index[$1.id]! }
        func make(_ paths: some Sequence<PathState>, _ kind: LaneKind) -> [Lane] {
            paths.sorted { index[$0.id]! < index[$1.id]! }.map {
                Lane(
                    id: $0.id, kind: kind, rail: $0.rail, label: $0.label, number: index[$0.id]! + 1,
                    soundingMs: $0.served >= Self.measured ? $0.p90FirstByteMs : 0, trippedLeftMs: $0.trippedLeftMs,
                    asleep: $0.asleep)
            }
        }
        let half = (reserve.count + 1) / 2
        return make(benched, .blocked) + make(reserve.prefix(half), .standby) + make(leader.map { [$0] } ?? [], .leader)
            + make(reserve.dropFirst(half), .standby) + make(calls.prefix(cables), .cable)
    }
}
