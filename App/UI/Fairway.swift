import SwiftUI

/// Seconds a dot takes between the device and a path's exit.
private let travelS = 1.6

/// Receipts filed between two statuses set off with their real spacing, squeezed into this much.
private let spreadS = 1.8

/// Where on its fairway a blocked flow is stopped.
private let dangerAt: CGFloat = 0.55

/// The most vessels on the chart at once; past that a burst is told by the dots alone.
private let maxShips = 40

/// Submarine cables are magenta on paper charts; the design code has no magenta, so the chart keeps its own.
private let cableColor = Color(night: 0xD58BE6, day: 0x9C3FA8)

/// Leader's buoys: where along the fairway, and on which side (port: red can; starboard: green cone).
private let buoys: [(CGFloat, Bool)] = [(0.3, true), (0.44, false), (0.64, true), (0.8, false)]

extension VoyageKind {
    fileprivate var seconds: Double {
        switch self {
        case .delivered: 1.7
        case .survey: 2.6
        case .blocked: 1.5
        }
    }
}

private struct Dot {
    let born: Double
    let lateral: CGFloat
}

/// A fairway as drawn: it eases to its place when the chart reshuffles, and fades in and out.
private final class Drawn {
    var lane: Lane
    var slot: CGFloat
    var y: CGFloat
    var alpha: CGFloat = 0
    var gone = false
    var downOwed = 0.0
    var upOwed = 0.0
    var down: [Dot] = []
    var up: [Dot] = []

    init(_ lane: Lane, slot: CGFloat) {
        self.lane = lane
        self.slot = slot
        y = slot
    }
}

private struct Ship {
    let voyage: Voyage
    let start: Double
}

private func shift(_ p: CGPoint, _ n: CGPoint, _ k: CGFloat) -> CGPoint { CGPoint(x: p.x + n.x * k, y: p.y + n.y * k) }

private func circle(_ c: CGPoint, _ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)) }

/// A fairway's line: a cubic leaving the harbour level and arriving level at the exit.
private struct Curve {
    let x0: CGFloat, y0: CGFloat, x3: CGFloat, y3: CGFloat
    var x1: CGFloat { x0 + (x3 - x0) * 0.38 }
    var x2: CGFloat { x3 - (x3 - x0) * 0.42 }

    func at(_ t: CGFloat) -> CGPoint {
        let u = 1 - t
        let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
        return CGPoint(x: a * x0 + b * x1 + c * x2 + d * x3, y: (a + b) * y0 + (c + d) * y3)
    }

    /// The unit normal on the port side, going out: left of the way from the harbour to the exit.
    func port(_ t: CGFloat) -> CGPoint {
        let u = 1 - t
        let dx = 3 * u * u * (x1 - x0) + 6 * u * t * (x2 - x1) + 3 * t * t * (x3 - x2)
        let dy = 6 * u * t * (y3 - y0)
        let len = max(hypot(dx, dy), 1e-3)
        return CGPoint(x: dy / len, y: -dx / len)
    }

    /// The line from `from` to `to`; a `wave` of that amplitude makes it a cable.
    func path(from: CGFloat = 0, to: CGFloat = 1, wave: CGFloat = 0, wavelength: CGFloat = 1) -> Path {
        var p = Path()
        let steps = 48
        let length = hypot(x3 - x0, y3 - y0) * 1.1
        for i in 0...steps {
            let t = from + (to - from) * CGFloat(i) / CGFloat(steps)
            var q = at(t)
            if wave > 0 { q = shift(q, port(t), wave * sin(2 * .pi * t * length / wavelength)) }
            if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
        }
        return p
    }
}

private func easeInOut(_ x: CGFloat) -> CGFloat { x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2 }

private func easeOut(_ x: CGFloat) -> CGFloat { 1 - pow(1 - x, 3) }

/// A little past full size and back: a buoy laid.
private func easeOutBack(_ x: CGFloat) -> CGFloat { 1 + 2.70158 * pow(x - 1, 3) + 1.70158 * pow(x - 1, 2) }

/// An obstruction on the chart: a dotted ring with a rock's cross.
private func danger(_ ctx: GraphicsContext, _ o: CGPoint, _ color: Color) {
    ctx.stroke(circle(o, 6), with: .color(color), style: StrokeStyle(lineWidth: 1.2, dash: [1.5, 2.5]))
    var cross = Path()
    cross.move(to: CGPoint(x: o.x - 3, y: o.y))
    cross.addLine(to: CGPoint(x: o.x + 3, y: o.y))
    cross.move(to: CGPoint(x: o.x, y: o.y - 3))
    cross.addLine(to: CGPoint(x: o.x, y: o.y + 3))
    ctx.stroke(cross, with: .color(color), lineWidth: 1.5)
}

private enum ChartFont {
    static let sounding = Font(FvStyle.metricSmall.font(.large).withSize(8))
    static let metric = Font(FvStyle.metricSmall.font(.large))
    static let label = Font(FvStyle.caption.font(.large))
}

/// The live chart. Fed every status and stepped every frame; everything in motion stands for something the core
/// reported: dots for the bytes a path carries, vessels for flows that ended, a burst for a flow that hit a block.
@Observable
final class Fairway {
    private let model = FairwayModel()
    @ObservationIgnored private var drawn: [String: Drawn] = [:]
    @ObservationIgnored private var waiting: [Ship] = []
    @ObservationIgnored private var ships: [Ship] = []
    @ObservationIgnored private var arrivals: [Double] = []
    @ObservationIgnored private var last = 0.0
    @ObservationIgnored private var fedMs: Int64 = 0
    @ObservationIgnored private var leaderIn: CGFloat = 0
    @ObservationIgnored private var sea = Sea.proving
    @ObservationIgnored private var still = false
    /// Whether anything but the tide moved on the last step; the chart's frames slow down when nothing does.
    @ObservationIgnored private(set) var moving = true

    private(set) var hidden = 0
    private(set) var cables = 0

    private static var nowMs: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    /// The tunnel's state (the leader's fairway draws in once delivery is proven) and whether to move at all.
    func show(sea: Sea, still: Bool) {
        if sea != .on { leaderIn = 0 }
        self.sea = sea
        self.still = still
        if still { settle() }
    }

    func feed(_ status: CoreStatus, now: Double = Date.timeIntervalSinceReferenceDate) {
        let nowMs = Self.nowMs
        let voyages = model.update(status, nowMs: nowMs)
        fedMs = nowMs
        let lanes = model.lanes
        let ids = Set(lanes.map(\.id))
        for d in drawn.values { d.gone = !ids.contains(d.lane.id) }
        for (i, lane) in lanes.enumerated() {
            let slot = (CGFloat(i) + 0.5) / CGFloat(lanes.count)
            let d = drawn[lane.id] ?? Drawn(lane, slot: slot)
            drawn[lane.id] = d
            d.lane = lane
            d.slot = slot
        }
        waiting.removeAll { now - $0.start > 3 }  // the chart was not stepping: old news
        let first = voyages.first?.atMs ?? 0
        for v in voyages where ids.contains(v.path) {
            waiting.append(Ship(voyage: v, start: now + min(max(Double(v.atMs - first) / 1000, 0), spreadS)))
        }
        if hidden != model.hidden { hidden = model.hidden }
        let n = lanes.filter { $0.kind == .cable }.count
        if cables != n { cables = n }
        if still { settle() }
        moving = true  // a fresh status may bring dots or vessels: the next step tells
    }

    private func settle() {
        drawn = drawn.filter { !$0.value.gone }
        for d in drawn.values {
            d.y = d.slot
            d.alpha = 1
            d.down.removeAll()
            d.up.removeAll()
        }
        waiting.removeAll()
        ships.removeAll()
        arrivals.removeAll()
        leaderIn = sea == .on ? 1 : 0
    }

    func step(_ now: Double) {
        guard !still, now > last else { return }  // a second chart on screen asks for the same frame
        let dt = last == 0 ? 0 : min(now - last, 0.1)
        last = now
        let nowMs = Self.nowMs
        let ease = CGFloat(1 - exp(-dt / 0.3))
        var moves = false
        for (id, d) in drawn {
            d.y += (d.slot - d.y) * ease
            if abs(d.slot - d.y) < 0.002 { d.y = d.slot }  // settled: the line stops moving
            d.alpha = min(max(d.alpha + CGFloat((d.gone ? -dt : dt) / 0.6), 0), 1)
            if d.gone && d.alpha == 0 {
                drawn[id] = nil
                continue
            }
            if !d.gone {
                let down = FairwayModel.dotsPerSecond(model.down(id, nowMs: nowMs))
                let up = FairwayModel.dotsPerSecond(model.up(id, nowMs: nowMs))
                d.downOwed += down * dt
                d.upOwed += up * dt / 2
                if down > 0 || up > 0 { moves = true }
            }
            while d.downOwed >= 1 {
                d.downOwed -= 1
                d.down.append(Dot(born: now, lateral: .random(in: -0.5...0.5)))
            }
            while d.upOwed >= 1 {
                d.upOwed -= 1
                d.up.append(Dot(born: now, lateral: .random(in: -0.5...0.5)))
            }
            d.down.removeAll { now - $0.born > travelS }
            d.up.removeAll { now - $0.born > travelS }
            if d.gone || d.y != d.slot || d.alpha < 1 || !d.down.isEmpty || !d.up.isEmpty { moves = true }
        }
        let due = waiting.filter { $0.start <= now }
        waiting.removeAll { $0.start <= now }
        for s in due where ships.count < maxShips && drawn[s.voyage.path]?.gone == false { ships.append(s) }
        ships.removeAll { s in
            let done = now - s.start > s.voyage.kind.seconds
            if done && s.voyage.kind == .delivered { arrivals.append(now) }
            return done
        }
        arrivals.removeAll { now - $0 > 1 }
        leaderIn = min(max(leaderIn + CGFloat((sea == .on ? dt : -dt) / 1.2), 0), 1)
        moving = moves || !waiting.isEmpty || !ships.isEmpty || !arrivals.isEmpty || leaderIn > 0 && leaderIn < 1
    }

    fileprivate func draw(_ ctx: GraphicsContext, size: CGSize, now: Double, expanded: Bool, ground: Color, more: String?) {
        let nowMs = Self.nowMs
        let w = size.width, h = size.height
        let hx: CGFloat = 22, ex = w - 18
        let top: CGFloat = expanded ? 44 : 16
        let bottom = h - (expanded ? 36 : 16)
        let hy = top + (bottom - top) * 0.62
        let k = w / 320

        // Depth contours, drifting with the tide.
        let tide = still ? 0 : CGFloat((now * 0.05).truncatingRemainder(dividingBy: 10_000))
        let gap: CGFloat = 30
        var contours = Path()
        var i: CGFloat = 0
        while i * gap < h + gap {
            var x = -10 * k
            while x <= w + 10 * k {
                let y = (i + 0.5) * gap + 7 * k * sin(x / (47 * k) + i * 1.7 + tide) + 4 * k * sin(x / (23 * k) + i - tide * 0.6)
                if x < 0 { contours.move(to: CGPoint(x: x, y: y)) } else { contours.addLine(to: CGPoint(x: x, y: y)) }
                x += 10 * k
            }
            i += 1
        }
        ctx.stroke(contours, with: .color(Palette.contour), lineWidth: 1)

        let lanes = drawn.values.sorted { ($0.lane.kind == .leader ? 1 : 0) < ($1.lane.kind == .leader ? 1 : 0) }
        var curves: [String: Curve] = [:]
        for d in lanes { curves[d.lane.id] = Curve(x0: hx, y0: hy, x3: ex, y3: top + (bottom - top) * d.y) }
        let dotted = StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [1, 5])

        // The fairways, the leader's on top.
        for d in lanes {
            let cv = curves[d.lane.id]!, a = d.alpha
            switch d.lane.kind {
            case .leader:
                ctx.stroke(cv.path(), with: .color(Palette.route.opacity(0.35 * a)), style: dotted)
                if leaderIn > 0 {
                    let p = cv.path(to: leaderIn)
                    ctx.stroke(p, with: .color(Palette.primary.opacity(0.12 * a)), style: StrokeStyle(lineWidth: 9, lineCap: .round))
                    ctx.stroke(p, with: .color(Palette.route.opacity(a)), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                }
            case .standby:
                ctx.stroke(cv.path(), with: .color(Palette.outline.opacity(0.9 * a)), style: dotted)
            case .blocked:
                ctx.stroke(
                    cv.path(to: dangerAt), with: .color(Palette.error.opacity(0.8 * a)),
                    style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [5, 5]))
                ctx.stroke(cv.path(from: dangerAt), with: .color(Palette.error.opacity(0.25 * a)), style: dotted)
                danger(ctx, cv.at(dangerAt), Palette.error.opacity(a))
            case .cable:
                ctx.stroke(
                    cv.path(wave: 2.5, wavelength: 14), with: .color(cableColor.opacity((d.lane.asleep ? 0.4 : 0.95) * a)),
                    style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: d.lane.asleep ? [4, 4] : []))
            }
        }

        // Soundings: each path's p90 first byte, in ms, written like depths.
        for d in lanes where d.lane.soundingMs > 0 && d.lane.kind != .cable && (expanded || d.lane.kind != .blocked) {
            let cv = curves[d.lane.id]!
            let t: CGFloat = d.lane.kind == .leader ? 0.52 : 0.62  // the leader's, clear of its buoys
            ctx.draw(
                Text(String(d.lane.soundingMs)).font(ChartFont.sounding).foregroundColor(Palette.onSurfaceVariant.opacity(0.45 * d.alpha)),
                at: shift(cv.at(t), cv.port(t), 6), anchor: .bottomLeading)
        }

        // The leader's buoys, laid as its fairway draws in: red cans to port, green cones to starboard.
        if let d = lanes.first(where: { $0.lane.kind == .leader }), let cv = curves[d.lane.id] {
            for (t, port) in buoys {
                let s = easeOutBack(min(max((leaderIn - t) / 0.12, 0), 1)) * d.alpha
                guard s > 0 else { continue }
                let o = shift(cv.at(t), cv.port(t), port ? 10 : -10)
                if port {
                    ctx.fill(
                        Path(roundedRect: CGRect(x: o.x - 3 * s, y: o.y - 4 * s, width: 6 * s, height: 8 * s), cornerRadius: 1),
                        with: .color(Palette.markPort))
                } else {
                    let r = 3.5 * s
                    var cone = Path()
                    cone.move(to: CGPoint(x: o.x - r, y: o.y + r))
                    cone.addLine(to: CGPoint(x: o.x, y: o.y - r))
                    cone.addLine(to: CGPoint(x: o.x + r, y: o.y + r))
                    cone.closeSubpath()
                    ctx.fill(cone, with: .color(Palette.markStarboard))
                }
            }
        }

        // Bytes: in from the exit to the device, and out (fainter) from the device.
        for d in lanes {
            let cv = curves[d.lane.id]!
            for dot in d.down {
                let age = CGFloat((now - dot.born) / travelS)
                guard (0...1).contains(age) else { continue }
                let o = shift(cv.at(1 - age), cv.port(1 - age), dot.lateral * 5)
                let f = min(1, min(age, 1 - age) * 6) * d.alpha
                ctx.fill(circle(o, 3.5), with: .color(Palette.primary.opacity(0.18 * f)))
                ctx.fill(circle(o, 1.6), with: .color(Palette.primary.opacity(f)))
            }
            for dot in d.up {
                let age = CGFloat((now - dot.born) / travelS)
                guard (0...1).contains(age) else { continue }
                let o = shift(cv.at(age), cv.port(age), dot.lateral * 5)
                ctx.fill(circle(o, 1.1), with: .color(Palette.route.opacity(0.45 * min(1, min(age, 1 - age) * 6) * d.alpha)))
            }
        }

        // Vessels: flows that ended, one each.
        for s in ships {
            guard let d = drawn[s.voyage.path], let cv = curves[s.voyage.path] else { continue }
            let u = CGFloat(min(max((now - s.start) / s.voyage.kind.seconds, 0), 1))
            switch s.voyage.kind {
            case .delivered:
                let r = 2.2 + 1.1 * CGFloat(log10(max(1, Double(s.voyage.bytes) / 1024)))
                for j in stride(from: 6, through: 0, by: -1) {
                    let o = cv.at(1 - easeInOut(min(max(u - CGFloat(j) * 0.03, 0), 1)))
                    if j == 0 {
                        ctx.fill(circle(o, r * 2.4), with: .color(Palette.success.opacity(0.22 * d.alpha)))
                        ctx.fill(circle(o, r), with: .color(Palette.success.opacity(d.alpha)))
                        ctx.fill(circle(o, r * 0.45), with: .color(Palette.route.opacity(0.9 * d.alpha)))
                    } else {
                        let tail = 1 - CGFloat(j) / 7
                        ctx.fill(circle(o, r * tail), with: .color(Palette.success.opacity(0.35 * tail * d.alpha)))
                    }
                }
            case .survey:
                ctx.stroke(circle(cv.at(easeInOut(1 - abs(1 - 2 * u))), 3.5), with: .color(Palette.tertiary.opacity(d.alpha)), lineWidth: 1.5)
                if (0.42...0.8).contains(u) {  // sounding the far end
                    let p = (u - 0.42) / 0.38
                    ctx.stroke(circle(cv.at(1), 4 + 12 * p), with: .color(Palette.tertiary.opacity((1 - p) * 0.7 * d.alpha)), lineWidth: 1)
                }
            case .blocked:
                if u < 0.5 {
                    ctx.fill(circle(cv.at(dangerAt * easeOut(u / 0.5)), 2.6), with: .color(Palette.error.opacity(d.alpha)))
                } else {
                    let p = (u - 0.5) / 0.5, o = cv.at(dangerAt)
                    ctx.fill(circle(o, 6 + 16 * p), with: .color(Palette.error.opacity((1 - p) * 0.3 * d.alpha)))
                    ctx.stroke(circle(o, 5 + 16 * p), with: .color(Palette.error.opacity((1 - p) * d.alpha)), lineWidth: 1.5)
                }
            }
        }

        // Exits.
        for d in lanes {
            let o = curves[d.lane.id]!.at(1), a = d.alpha
            switch d.lane.kind {
            case .leader:
                ctx.fill(circle(o, 5), with: .color(ground.opacity(a)))
                ctx.stroke(circle(o, 5), with: .color(Palette.outline.opacity(a * (1 - leaderIn))), lineWidth: 2)
                ctx.fill(circle(o, 5), with: .color(Palette.success.opacity(a * leaderIn)))
            case .standby:
                ctx.fill(circle(o, 3.5), with: .color(ground.opacity(a)))
                ctx.stroke(circle(o, 3.5), with: .color(Palette.outline.opacity(a)), lineWidth: 1.5)
            case .blocked:
                ctx.stroke(
                    Path(roundedRect: CGRect(x: o.x - 3.5, y: o.y - 3.5, width: 7, height: 7), cornerRadius: 1.5),
                    with: .color(Palette.error.opacity(a)), lineWidth: 1.5)
            case .cable:
                ctx.fill(circle(o, 3.5), with: .color(ground.opacity(a)))
                if d.lane.asleep {
                    ctx.stroke(circle(o, 3.5), with: .color(cableColor.opacity(0.6 * a)), lineWidth: 1.5)
                } else {
                    ctx.fill(circle(o, 3.5), with: .color(cableColor.opacity(a)))
                }
            }
        }

        // The harbour: the device. It flashes when a delivered flow comes in.
        let harbour = CGPoint(x: hx, y: hy)
        for t0 in arrivals {
            let p = CGFloat(now - t0)
            ctx.stroke(circle(harbour, 6 + 22 * p), with: .color(Palette.success.opacity((1 - p) * 0.5)), lineWidth: 1.5)
        }
        if let lastIn = arrivals.last, now - lastIn < 0.6 {
            let glow = 1 - (now - lastIn) / 0.6
            ctx.fill(
                circle(harbour, 26),
                with: .radialGradient(
                    Gradient(colors: [Palette.success.opacity(0.45 * glow), .clear]), center: harbour, startRadius: 0, endRadius: 26))
        }
        ctx.fill(circle(harbour, 6), with: .color(ground))
        ctx.stroke(circle(harbour, 6), with: .color(Palette.route), lineWidth: 2)
        ctx.fill(circle(harbour, 2), with: .color(Palette.route))

        // Words: the leader's rate always; in full, every fairway's name, rate and countdown, and the totals.
        for d in lanes {
            let o = curves[d.lane.id]!.at(1)
            let rate = model.down(d.lane.id, nowMs: nowMs)
            var lines: [Text] = []
            if expanded {
                let name = d.lane.label ?? L("path_n", d.lane.number)
                let line = (name.count > 26 ? String(name.prefix(25)) + "…" : name) + " · " + (railNames[d.lane.rail] ?? d.lane.rail)
                let tone = d.lane.kind == .blocked ? Palette.error : d.lane.kind == .leader ? Palette.onSurface : Palette.onSurfaceVariant
                lines.append(Text(line).font(ChartFont.label).foregroundColor(tone.opacity(d.alpha)))
            }
            if rate >= 1024 && (expanded || d.lane.kind == .leader) {
                lines.append(Text("↓ " + L("per_second", Fmt.bytes(Int64(rate)))).font(ChartFont.metric).foregroundColor(Palette.route.opacity(d.alpha)))
            }
            let left = d.lane.trippedLeftMs - (nowMs - fedMs)
            if expanded && d.lane.kind == .blocked && left > 0 {
                lines.append(
                    Text(L("unit_sec", Int64((Double(left) / 1000).rounded(.up)))).font(ChartFont.metric)
                        .foregroundColor(Palette.error.opacity(d.alpha)))
            }
            var y = o.y - 7
            for t in lines.reversed() {
                let r = ctx.resolve(t)
                let height = r.measure(in: CGSize(width: w / 2, height: 100)).height
                ctx.draw(r, at: CGPoint(x: o.x + 6, y: y), anchor: .bottomTrailing)
                y -= height
            }
        }
        if expanded {
            let totals =
                "↓ " + L("per_second", Fmt.bytes(Int64(model.downTotal(nowMs: nowMs)))) + "   ↑ "
                + L("per_second", Fmt.bytes(Int64(model.upTotal(nowMs: nowMs))))
            ctx.draw(Text(totals).font(ChartFont.metric).foregroundColor(Palette.onSurface), at: CGPoint(x: 16, y: 12), anchor: .topLeading)
            if let more {
                ctx.draw(Text(more).font(ChartFont.label).foregroundColor(Palette.onSurfaceVariant), at: CGPoint(x: 16, y: h - 12), anchor: .bottomLeading)
            }
        }
    }
}

/// The chart's frames (аудит 21.11): 30 a second while anything but the tide moves (a quarter of what a 120 Hz screen
/// would draw), 8 while only the tide drifts, as on Android, and one a second when the system asks for few.
private struct ChartFrames: TimelineSchedule {
    let fairway: Fairway

    func entries(from start: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        var next = start
        return AnyIterator {
            defer { next += mode == .lowFrequency ? 1 : fairway.moving ? 1.0 / 30 : 1.0 / 8 }
            return next
        }
    }
}

/// The live chart: on the status hero, where a tap opens it full screen, or full screen itself.
struct LiveChart: View {
    let fairway: Fairway
    let sea: Sea
    var expanded = false
    var onOpen: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let more = fairway.hidden > 0 ? L("fairway_more", fairway.hidden) : nil
        let ground = expanded ? Palette.surface : Palette.surfaceContainerLow
        let chart = Group {
            if reduced {
                TimelineView(.periodic(from: .now, by: 1)) { canvas($0.date, ground: ground, more: more) }
            } else {
                TimelineView(ChartFrames(fairway: fairway)) { canvas($0.date, ground: ground, more: more) }
            }
        }
        .onAppear { fairway.show(sea: sea, still: reduced) }
        .onChange(of: sea) { fairway.show(sea: sea, still: reduced) }
        .onChange(of: reduced) { fairway.show(sea: sea, still: reduced) }
        .accessibilityElement()
        .accessibilityLabel(L("fairway_description"))
        if let onOpen {
            Button(action: onOpen) { chart.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityHint(L("fairway_open"))
        } else {
            chart
        }
    }

    private func canvas(_ date: Date, ground: Color, more: String?) -> some View {
        Canvas { ctx, size in
            let now = date.timeIntervalSinceReferenceDate
            fairway.step(now)
            fairway.draw(ctx, size: size, now: now, expanded: expanded, ground: ground, more: more)
        }
    }
}

/// The live chart full screen, with what its marks mean.
struct FairwayScreen: View {
    let fairway: Fairway
    let sea: Sea
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L("fairway")).fv(.title).foregroundStyle(Palette.onSurface)
                Spacer(minLength: 0)
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
                }
                .tint(Palette.onSurfaceVariant)
                .accessibilityLabel(L("close"))
            }
            .padding(.leading, 20).padding(.trailing, 8)
            LiveChart(fairway: fairway, sea: sea, expanded: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Legend(cables: fairway.cables > 0)
                .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 12)
        }
        .background(Palette.surface.ignoresSafeArea())
    }
}

private struct Legend: View {
    let cables: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Key(text: L("legend_harbour")) { ctx, size in
                let o = CGPoint(x: size.width / 2, y: size.height / 2)
                ctx.stroke(circle(o, 5), with: .color(Palette.route), lineWidth: 2)
                ctx.fill(circle(o, 1.6), with: .color(Palette.route))
            }
            Key(text: L("legend_leader")) { ctx, size in
                let y = size.height / 2
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                line.addLine(to: CGPoint(x: size.width, y: y))
                ctx.stroke(line, with: .color(Palette.route), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                ctx.fill(Path(roundedRect: CGRect(x: size.width * 0.3, y: y - 9, width: 4, height: 5), cornerRadius: 1), with: .color(Palette.markPort))
                let x = size.width * 0.65
                var cone = Path()
                cone.move(to: CGPoint(x: x - 2.5, y: y + 9))
                cone.addLine(to: CGPoint(x: x, y: y + 4))
                cone.addLine(to: CGPoint(x: x + 2.5, y: y + 9))
                cone.closeSubpath()
                ctx.fill(cone, with: .color(Palette.markStarboard))
            }
            Key(text: L("legend_reserve")) { ctx, size in
                var line = Path()
                line.move(to: CGPoint(x: 0, y: size.height / 2))
                line.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                ctx.stroke(line, with: .color(Palette.outline), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [1, 5]))
            }
            Key(text: L("legend_benched")) { ctx, size in
                let y = size.height / 2
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                line.addLine(to: CGPoint(x: size.width * 0.6, y: y))
                ctx.stroke(line, with: .color(Palette.error), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [5, 5]))
                danger(ctx, CGPoint(x: size.width * 0.72, y: y), Palette.error)
            }
            if cables {
                Key(text: L("legend_cable")) { ctx, size in
                    var p = Path()
                    var x: CGFloat = 0
                    while x <= size.width {
                        let y = size.height / 2 + 2.5 * sin(2 * .pi * x / 14)
                        if x == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
                        x += 1
                    }
                    ctx.stroke(p, with: .color(cableColor), lineWidth: 1.5)
                }
            }
            Key(text: L("legend_dots")) { ctx, size in
                for f in [0.2, 0.5, 0.8] {
                    let o = CGPoint(x: size.width * f, y: size.height / 2)
                    ctx.fill(circle(o, 3.5), with: .color(Palette.primary.opacity(0.18)))
                    ctx.fill(circle(o, 1.6), with: .color(Palette.primary))
                }
            }
            Key(text: L("legend_delivered")) { ctx, size in
                let o = CGPoint(x: size.width * 0.35, y: size.height / 2)
                for j in stride(from: 5, through: 1, by: -1) {
                    let tail = 1 - CGFloat(j) / 6
                    ctx.fill(circle(CGPoint(x: o.x + CGFloat(j) * 3, y: o.y), 3.5 * tail), with: .color(Palette.success.opacity(0.35 * tail)))
                }
                ctx.fill(circle(o, 8), with: .color(Palette.success.opacity(0.22)))
                ctx.fill(circle(o, 3.5), with: .color(Palette.success))
            }
            Key(text: L("legend_survey")) { ctx, size in
                ctx.stroke(circle(CGPoint(x: size.width / 2, y: size.height / 2), 3.5), with: .color(Palette.tertiary), lineWidth: 1.5)
            }
            Key(text: L("legend_burst")) { ctx, size in
                let o = CGPoint(x: size.width / 2, y: size.height / 2)
                ctx.fill(circle(o, 7), with: .color(Palette.error.opacity(0.3)))
                ctx.stroke(circle(o, 6), with: .color(Palette.error), lineWidth: 1.5)
            }
            HStack(spacing: 8) {
                Text("610").font(ChartFont.sounding.leading(.tight)).foregroundStyle(Palette.onSurfaceVariant)
                    .frame(width: 28, alignment: .center)
                Text(L("legend_soundings")).fv(.caption).foregroundStyle(Palette.onSurfaceVariant)
            }
            Text(L("fairway_honest")).fv(.caption).foregroundStyle(Palette.onSurfaceVariant.opacity(0.8)).padding(.top, 6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct Key: View {
    let text: String
    let symbol: (GraphicsContext, CGSize) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Canvas { ctx, size in symbol(ctx, size) }.frame(width: 28, height: 18).accessibilityHidden(true)
            Text(text).fv(.caption).foregroundStyle(Palette.onSurfaceVariant)
        }
    }
}
