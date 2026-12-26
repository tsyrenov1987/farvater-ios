import SwiftUI

/// The rose of paths: one ray for each path the switchboard runs, its length the share it delivered, the leader in
/// green. The middle is the connect button. The check of the routes draws its results on the same rose. Before the tunnel is up the rose is an empty dashed dial. Each path keeps
/// its place on the dial; rays ease to their new length and colour, a new leader gets a pulse, and beads run along the
/// paths that carried bytes since the last update. With Reduce Motion the rays only change colour and length.
struct Compass: View {
    let state: TunnelState
    let status: CoreStatus
    var progress: Progress?
    /// The check of the routes with no tunnel up: true while it runs, false before and after. nil is the tunnel's rose.
    var check: Bool?
    let nowMs: Int64
    let onConnect: () -> Void
    let onStop: () -> Void
    /// A tap on the rose itself: every path.
    let onPaths: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var motion = RoseMotion()

    var body: some View {
        let conn = check.map { $0 ? Conn.working : .off } ?? state.conn
        let live = (check != nil || state.live) && !status.paths.isEmpty
        let now = Date().timeIntervalSinceReferenceDate
        let _ = motion.sync(status, live: live, nowMs: nowMs, now: now)
        let off = (conn == .off || conn == .failed) && !(check != nil && live)
        let still = reduced
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let hub = side * 0.17
            ZStack {
                Button(action: onPaths) {
                    ZStack {
                        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: still || !motion.busy(now))) { t in
                            Canvas { ctx, size in
                                let at = still ? .infinity : t.date.timeIntervalSinceReferenceDate
                                Dial.draw(ctx, size: size, off: off)
                                if check != nil && !live { Dial.places(ctx, size: size, hub: hub) }
                                motion.draw(ctx, size: size, hub: hub, at: at, still: still)
                            }
                        }
                        if conn == .working && !reduced { Sweep(hub: hub) }
                    }
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(!live)
                .accessibilityLabel(L("tab_paths"))
                .accessibilityValue(live ? pathsAndRails(status) : "")
                Hub(state: state, conn: conn, checks: check != nil, progress: progress, onConnect: onConnect, onStop: onStop)
                    .frame(width: hub * 2, height: hub * 2)
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// Rings, the bearing ticks and the north mark.
private enum Dial {
    static func radius(_ size: CGSize) -> CGFloat { min(size.width, size.height) / 2 - 18 }

    static func draw(_ ctx: GraphicsContext, size: CGSize, off: Bool) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let r = radius(size)
        for k in [0.45, 0.72, 1.0] {
            let rr = r * k
            let ring = Path(ellipseIn: CGRect(x: c.x - rr, y: c.y - rr, width: rr * 2, height: rr * 2))
            ctx.stroke(
                ring, with: .color(k == 1 ? Palette.outline : Palette.outlineVariant),
                style: StrokeStyle(lineWidth: 1, dash: off || k < 1 ? [2, 5] : []))
        }
        // Bearing ticks every 15°, longer every 45°.
        for i in 0..<24 {
            let a = Double(i) * .pi / 12 - .pi / 2
            let long = i % 6 == 0
            var tick = Path()
            tick.move(to: point(c, r: r, a: a))
            tick.addLine(to: point(c, r: r - (long ? 9 : 4), a: a))
            ctx.stroke(tick, with: .color(long ? Palette.onSurfaceVariant : Palette.outline), lineWidth: long ? 1.5 : 1)
        }
        let north = Text(verbatim: "N").font(Font(FvStyle.chipLabel.font(.large))).foregroundColor(Palette.onSurfaceVariant)
        ctx.draw(north, at: CGPoint(x: c.x, y: c.y - r - 4), anchor: .bottom)
    }

    /// Before the check: a place for each ray, still empty.
    @MainActor static func places(_ ctx: GraphicsContext, size: CGSize, hub: CGFloat) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let r = radius(size)
        for i in 0..<RoseMotion.most {
            let a = Double(i) / Double(RoseMotion.most) * 2 * .pi - .pi / 2
            var ray = Path()
            ray.move(to: point(c, r: hub + 8, a: a))
            ray.addLine(to: point(c, r: r - 12, a: a))
            ctx.stroke(ray, with: .color(Palette.outlineVariant), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [1, 6]))
        }
    }

    static func point(_ c: CGPoint, r: CGFloat, a: Double) -> CGPoint {
        CGPoint(x: c.x + r * CGFloat(cos(a)), y: c.y + r * CGFloat(sin(a)))
    }
}

/// How one ray is drawn.
struct RayLook: Equatable {
    var color: Color
    var width: CGFloat
    var dashed = false
    var benched = false
    var leading = false
}

/// The rays between status updates: which place on the dial each shown path holds, the length and look it eases from
/// and to, the pulse along a new leader and when each path last carried bytes. Times are seconds since the reference
/// date; `.infinity` draws every ray at its target.
@MainActor final class RoseMotion {
    struct Ray {
        var slot: Int
        var fromLen: Double
        var toLen: Double
        var from: RayLook
        var to: RayLook
        var t0: Double
        var leaving = false
        var bytes: Int64
        var flowAt = -Double.infinity

        func progress(_ now: Double) -> Double { min(max((now - t0) / RoseMotion.ease, 0), 1) }
        func len(_ now: Double) -> Double {
            let k = progress(now)
            return fromLen + (toLen - fromLen) * (1 - pow(1 - k, 3))
        }
    }

    static let ease = 0.5
    static let pulseTime = 0.9
    /// Beads run this long after a path's bytes last grew: a little over the two seconds between updates.
    static let flowTime = 2.6
    /// The most rays the dial holds; the rest of the paths are on the paths screen.
    static let most = 36

    private(set) var rays: [String: Ray] = [:]
    private(set) var capacity = 0
    private(set) var pulse: (id: String, t0: Double)?
    private var last: CoreStatus?
    private var lastLive = false
    private var leader = ""

    /// Takes a new status: places entering paths in free places, lets the paths that left shrink away, retargets the
    /// rest from where they are now. Repeats of the same status change nothing.
    func sync(_ status: CoreStatus, live: Bool, nowMs: Int64, now: Double) {
        guard status != last || live != lastLive else { return }
        last = status
        lastLive = live
        guard live else {
            rays = [:]
            capacity = 0
            leader = ""
            pulse = nil
            return
        }
        let ranked = status.ranked
        let cap = min(Self.most, ranked.count)
        if cap != capacity {
            // A catalogue with a different number of paths: lay the places out again, keeping their order.
            let kept = rays.filter { !$0.value.leaving }.sorted { $0.value.slot < $1.value.slot }
            rays = [:]
            for (i, (id, r)) in kept.prefix(cap).enumerated() { rays[id] = Ray(slot: i, fromLen: r.toLen, toLen: r.toLen, from: r.to, to: r.to, t0: now, bytes: r.bytes) }
            capacity = cap
        }
        let shown = Array(ranked.prefix(cap))
        let ids = Set(shown.map(\.id))
        rays = rays.filter { !($0.value.leaving && $0.value.progress(now) >= 1) }
        for (id, r) in rays where !ids.contains(id) && !r.leaving {
            rays[id] = Ray(slot: r.slot, fromLen: r.len(now), toLen: 0, from: r.to, to: r.to, t0: now, leaving: true, bytes: r.bytes)
        }
        let best = max(shown.map(\.delivMean).max() ?? 0, 0.0001)
        for p in shown {
            let mood = status.mood(p, nowMs: nowMs)
            let look = Self.look(mood, carried: p.receipts > 0)
            let len = mood == .benched ? 0.16 : p.receipts > 0 ? max(p.delivMean / best, 0.14) : 0.1
            let bytes = p.upBytes + p.downBytes
            if var r = rays[p.id] {
                if r.toLen != len || r.to != look || r.leaving {
                    // Back from the bench, or back on the dial: the ray grows again from the middle.
                    let regrow = (r.to.benched && !look.benched) || r.leaving
                    r.fromLen = regrow ? 0 : r.len(now)
                    r.from = r.to
                    r.toLen = len
                    r.to = look
                    r.t0 = now
                    r.leaving = false
                }
                if bytes > r.bytes { r.flowAt = now }
                r.bytes = bytes
                rays[p.id] = r
            } else {
                let used = Set(rays.values.map(\.slot))
                var slot = (0..<cap).first { !used.contains($0) }
                if slot == nil, let gone = rays.first(where: { $0.value.leaving }) {
                    slot = gone.value.slot
                    rays[gone.key] = nil
                }
                guard let slot else { continue }
                rays[p.id] = Ray(slot: slot, fromLen: 0, toLen: len, from: look, to: look, t0: now, bytes: bytes)
            }
        }
        let lead = shown.first(where: \.leader)?.id ?? ""
        if lead != leader {
            leader = lead
            pulse = lead.isEmpty ? nil : (lead, now)
        }
    }

    /// Whether anything moves at `now`: a ray easing, a pulse, or beads on a path that carried bytes.
    func busy(_ now: Double) -> Bool {
        if let pulse, now - pulse.t0 < Self.pulseTime { return true }
        return rays.values.contains { $0.progress(now) < 1 || now - $0.flowAt < Self.flowTime }
    }

    func draw(_ ctx: GraphicsContext, size: CGSize, hub: CGFloat, at now: Double, still: Bool) {
        guard capacity > 0 else { return }
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let r = Dial.radius(size)
        let inner = hub + 8
        let reach = r - 6 - inner
        func angle(_ slot: Int) -> Double { Double(slot) / Double(capacity) * 2 * .pi - .pi / 2 }
        func at(_ slot: Int, _ f: Double) -> CGPoint { Dial.point(c, r: inner + reach * f, a: angle(slot)) }
        for ray in rays.values {
            let len = ray.len(now)
            guard len > 0.01 else { continue }
            var path = Path()
            path.move(to: at(ray.slot, 0))
            path.addLine(to: at(ray.slot, len))
            let k = ray.progress(now)
            for (look, alpha) in k < 1 ? [(ray.from, 1 - k), (ray.to, k)] : [(ray.to, 1.0)] {
                ctx.stroke(
                    path, with: .color(look.color.opacity(alpha)),
                    style: StrokeStyle(lineWidth: look.width, lineCap: .round, dash: look.dashed ? [2, 3] : []))
            }
            let tip = at(ray.slot, len)
            if ray.to.leading {
                ctx.fill(Path(ellipseIn: CGRect(x: tip.x - 5, y: tip.y - 5, width: 10, height: 10)), with: .color(Palette.success.opacity(k)))
            }
            // Beads outward along a path that is carrying bytes.
            if !still, !ray.to.benched, now - ray.flowAt < Self.flowTime, len > 0.2 {
                let fade = 1 - max(0, (now - ray.flowAt) - (Self.flowTime - 0.6)) / 0.6
                for j in 0..<2 {
                    let f = (now * 0.8 + Double(j) * 0.5 + Double(ray.slot) * 0.137).truncatingRemainder(dividingBy: 1) * len
                    let b = at(ray.slot, f)
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: b.x - 2.5, y: b.y - 2.5, width: 5, height: 5)),
                        with: .color(Palette.onSurface.opacity(0.85 * fade)))
                }
            }
        }
        // A new leader: a green wave runs out from the hub along its ray, then its tip flashes.
        if !still, let pulse, let ray = rays[pulse.id] {
            let k = (now - pulse.t0) / Self.pulseTime
            if k >= 0 && k < 1 {
                let len = ray.len(now)
                let head = min(k / 0.7, 1) * len
                var wave = Path()
                wave.move(to: at(ray.slot, max(head - 0.25, 0)))
                wave.addLine(to: at(ray.slot, head))
                ctx.stroke(wave, with: .color(Palette.success.opacity(0.9 * (1 - k * 0.6))), style: StrokeStyle(lineWidth: 8, lineCap: .round))
                if k > 0.6 {
                    let f = (k - 0.6) / 0.4
                    let tip = at(ray.slot, len)
                    let rr = 6 + 14 * f
                    ctx.stroke(
                        Path(ellipseIn: CGRect(x: tip.x - rr, y: tip.y - rr, width: rr * 2, height: rr * 2)),
                        with: .color(Palette.success.opacity(1 - f)), lineWidth: 2)
                }
            }
        }
    }

    static func look(_ mood: Mood, carried: Bool) -> RayLook {
        switch mood {
        case .leading: RayLook(color: Palette.success, width: 4, leading: true)
        case .scouting: RayLook(color: Palette.tertiary, width: 2)
        case .reserve: RayLook(color: Palette.primary.opacity(carried ? 0.8 : 0.4), width: 2)
        case .benched: RayLook(color: Palette.error, width: 2, dashed: true, benched: true)
        }
    }
}

/// While connecting, a beam goes round the dial like a radar's.
private struct Sweep: View {
    let hub: CGFloat

    var body: some View {
        TimelineView(.animation) { t in
            let turn = t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.4) / 2.4
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let r = min(size.width, size.height) / 2 - 18
                let a = turn * 2 * .pi - .pi / 2
                var wedge = Path()
                wedge.move(to: c)
                wedge.addArc(center: c, radius: r, startAngle: .radians(a - 0.5), endAngle: .radians(a), clockwise: false)
                wedge.closeSubpath()
                ctx.fill(
                    wedge,
                    with: .conicGradient(
                        Gradient(colors: [Palette.primary.opacity(0), Palette.primary.opacity(0.28)]), center: c,
                        angle: .radians(a - 0.5)))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The middle of the rose: start, stop, or try again; while connecting, a ring fills as the test file arrives.
private struct Hub: View {
    let state: TunnelState
    let conn: Conn
    /// The button starts and stops the check, not the tunnel.
    var checks = false
    var progress: Progress?
    let onConnect: () -> Void
    let onStop: () -> Void

    var body: some View {
        let stops = conn == .working || conn == .on || state == .silent
        let (word, label): (String, String) =
            switch conn {
            case .off: checks ? (L("hub_check"), L("check_button")) : (L("hub_start"), L("connect"))
            case .working: checks ? (L("hub_stop"), L("check_stop")) : (L("hub_stop"), L("abort"))
            case .on: (L("hub_stop"), L("disconnect"))
            case .failed: state == .silent ? (L("hub_stop"), L("disconnect")) : (L("retry"), L("retry"))
            }
        let fraction: Double? =
            if conn == .working, let progress, progress.total > 0 {
                min(max(Double(progress.bytes) / Double(progress.total), 0), 1)
            } else { nil }
        let (fill, ink, edge): (Color, Color, Color) =
            switch conn {
            case .off: (Palette.primary, Palette.onPrimary, Palette.primary)
            case .working: (Palette.surfaceContainerHigh, Palette.onSurface, Palette.outline)
            case .on: (Palette.surfaceContainerLow, Palette.success, Palette.success)
            case .failed: (Palette.errorContainer, Palette.onErrorContainer, Palette.error)
            }
        Button(action: stops ? onStop : onConnect) {
            ZStack {
                Circle().fill(fill)
                Circle().strokeBorder(edge, lineWidth: 2)
                if let fraction {
                    Circle().trim(from: 0, to: fraction).rotation(.degrees(-90))
                        .stroke(Palette.primary, style: StrokeStyle(lineWidth: 4, lineCap: .round)).padding(2)
                        .animation(.spring(duration: 0.3), value: fraction)
                }
                VStack(spacing: 2) {
                    Text(word.uppercased()).fv(.chipLabel).lineLimit(1).minimumScaleFactor(0.6)
                    if let fraction {
                        Text(verbatim: "\(Int((fraction * 100).rounded())) %").fv(.metricSmall).contentTransition(.numericText())
                    } else {
                        Image(systemName: stops ? "stop.fill" : conn == .failed ? "arrow.clockwise" : checks ? "scope" : "power").symbolFont(18, .semibold)
                    }
                }
                .foregroundStyle(ink)
                .padding(8)
                .barTextSize()
            }
            .contentShape(Circle())
        }
        .buttonStyle(HubPress())
        .accessibilityLabel(label)
        .accessibilityValue(fraction.map { Text("\(Int(($0 * 100).rounded())) %") } ?? Text(""))
        .animation(.smooth(duration: 0.35), value: conn)
    }
}

private struct HubPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Under the rose: whether the VPN is on, in words anyone knows, and one plain line on what it means or what to do next.
/// Routes, addresses and figures are on the "Details" page.
struct StateLine: View {
    let state: TunnelState
    /// The country sites see while the VPN is on, a two-letter code; nil until it is known.
    let country: String?

    var body: some View {
        let (tone, label): (Color, String) =
            switch state {
            case .off: (Palette.onSurfaceVariant, "VPN")
            case .loading: (Palette.tertiary, "VPN")
            case .proving(let attempt, _): (Palette.tertiary, attempt > 1 ? L("hero_attempt", attempt) : "VPN")
            case .on(_, let sinceMs, _): (Palette.success, L("hero_since", Fmt.clock(sinceMs)))
            case .failed: (Palette.error, L("state_failed"))
            case .silent: (Palette.error, "VPN")
            }
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Rectangle().fill(tone).frame(width: 8, height: 8)
                WholeWords(label.uppercased(), .stateLabel).foregroundStyle(tone).oneLine()
            }
            content
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// The tunnel takes the traffic only after data has come through it (`PacketTunnelProvider.route`); until then the
    /// phone is online as it was, and nobody should think otherwise.
    private var ownInternet: some View {
        WholeWords(L("state_own_internet"), .bodySmall).foregroundStyle(Palette.onSurfaceVariant)
    }

    @ViewBuilder private var content: some View {
        switch state {
        case .off:
            WholeWords(L("state_off"), .headline).foregroundStyle(Palette.onSurface)
        case .loading:
            WholeWords(L("state_connecting"), .headline).foregroundStyle(Palette.onSurface)
            ownInternet
        case .proving:
            WholeWords(L("state_checking"), .headline).foregroundStyle(Palette.onSurface)
            ownInternet
        case .on(_, _, let fromSaved):
            WholeWords(L("widget_on"), .headline).foregroundStyle(Palette.onSurface)
            if let name = country.flatMap({ Fmt.uiLocale.localizedString(forRegionCode: $0) }) {
                WholeWords(L("hero_country", name), .bodySmall).foregroundStyle(Palette.onSurfaceVariant)
            }
            if fromSaved { WholeWords(L("catalogue_saved_copy"), .caption).foregroundStyle(Palette.tertiary) }
        case .failed(let reason, let detail):
            // Orden turned the code down: that is what to say, not that something failed to load.
            let refused = reason == .catalogue ? CodeSheet.refusal(detail) : nil
            let (title, hint): (String, String) =
                switch reason {
                case .catalogue where refused != nil:
                    refused?.ended == true ? (L("fail_ended"), L("fail_ended_hint")) : (L("fail_code"), refused?.text ?? "")
                case .noCatalogue: (L("fail_no_catalogue"), L("fail_no_catalogue_hint"))
                case .catalogue: (L("fail_catalogue"), L("fail_catalogue_hint"))
                case .permission: (L("fail_permission"), L("fail_permission_hint"))
                case .establish: (L("fail_establish"), L("fail_establish_hint"))
                case .tunnel: (L("fail_tunnel"), L("fail_tunnel_hint"))
                case .coreDied: (L("fail_core"), L("fail_core_hint"))
                }
            // The core's own message is left out on purpose: it can carry addresses, and screenshots travel.
            let problem = reason == .catalogue && refused == nil ? CatalogueProblem(error: detail) : nil
            let unread = problem?.unread == true
            let because = unread ? nil : problem?.reason
            WholeWords(title, .headline).foregroundStyle(Palette.onSurface)
            WholeWords([because.map { $0.prefix(1).uppercased() + $0.dropFirst() + "." }, unread ? L("import_unread") : hint].compactMap { $0 }.joined(separator: " "), .bodySmall)
                .foregroundStyle(Palette.onSurfaceVariant)
        case .silent:
            WholeWords(L("state_silent"), .headline).foregroundStyle(Palette.onSurface)
            WholeWords(L("state_silent_hint"), .bodySmall).foregroundStyle(Palette.onSurfaceVariant)
        }
    }
}

/// The one screen: the masthead with "More", the rose with its button, the state in plain words, and under it one row to
/// the connection's details while it is on, then the account. Everything else is on the "More" page.
struct HomeScreen<Details: View>: View {
    let state: TunnelState
    let status: CoreStatus
    let progress: Progress
    /// The country sites see while the VPN is on, a two-letter code.
    let country: String?
    let nowMs: Int64
    let onConnect: () -> Void
    let onStop: () -> Void
    let onPaths: () -> Void
    let onMore: () -> Void
    @ViewBuilder let details: Details

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Masthead {
                    Button(action: onMore) {
                        Image(systemName: "ellipsis").symbolFont(20, .semibold).rotationEffect(.degrees(90))
                            .foregroundStyle(Palette.onSurface)
                            .frame(width: 48, height: 48).contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("more"))
                }
                Compass(
                    state: state, status: status, progress: progress, nowMs: nowMs, onConnect: onConnect, onStop: onStop,
                    onPaths: onPaths
                )
                .frame(maxWidth: 340)
                .frame(maxWidth: .infinity)
                StateLine(state: state, country: country)
                details
            }
            .frame(maxWidth: 560)
            .padding(.horizontal, 20).padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
    }
}

/// The app's mark: the rose of paths on its indigo tile, as on the home-screen icon (design/icon/rose.py) and in
/// Kilvater One's masthead on Android.
struct RoseMark: View {
    var body: some View {
        Canvas { ctx, size in
            let k = size.width / 1024
            func p(_ ang: Double, _ l: Double) -> CGPoint {
                let a = ang * .pi / 180
                return CGPoint(x: (512 + l * cos(a)) * k, y: (512 - l * sin(a)) * k)
            }
            func line(_ a: CGPoint, _ b: CGPoint, _ w: Double, _ c: Color) {
                var path = Path()
                path.move(to: a)
                path.addLine(to: b)
                ctx.stroke(path, with: .color(c), style: StrokeStyle(lineWidth: w * k, lineCap: .round))
            }
            func dot(_ c: CGPoint, _ r: Double, _ color: Color) {
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - r * k, y: c.y - r * k, width: 2 * r * k, height: 2 * r * k)), with: .color(color))
            }
            ctx.fill(
                Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 230 * k, style: .continuous),
                with: .linearGradient(
                    Gradient(colors: [Color(red: 0x2A / 255, green: 0x3E / 255, blue: 0xF0 / 255), Color(red: 0x0A / 255, green: 0x12 / 255, blue: 0x70 / 255)]),
                    startPoint: .zero, endPoint: CGPoint(x: size.width * 0.2, y: size.height)))
            let hub = CGPoint(x: 512 * k, y: 512 * k)
            for i in 0..<24 { dot(p(Double(i) * 15 + 7.5, 368), 17, Color(red: 0xB6 / 255, green: 0xBD / 255, blue: 0xF9 / 255).opacity(0.6)) }
            for (ang, l) in [(140.0, 245.0), (198, 200), (282, 262), (332, 205)] {
                line(hub, p(ang, l), 46, Color(red: 0xD7 / 255, green: 0xDB / 255, blue: 0xFC / 255))
                dot(p(ang, l), 35, .white)
            }
            for i in 0..<3 { line(p(243, 104 + Double(i) * 64), p(243, 116 + Double(i) * 64), 34, Color(red: 0xE2 / 255, green: 0x57 / 255, blue: 0x4C / 255)) }
            let green = Color(red: 0x4C / 255, green: 0xDF / 255, blue: 0x96 / 255)
            line(hub, p(45, 312), 66, green)
            dot(p(45, 312), 58, green)
            dot(hub, 80, .white)
            dot(hub, 36, Color(red: 0x11 / 255, green: 0x25 / 255, blue: 0xD5 / 255))
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// The masthead of the one screen and the first one: the mark, the name in small capitals, then its actions.
struct Masthead<Actions: View>: View {
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: 8) {
            RoseMark().frame(width: 24, height: 24)
            Text(verbatim: "FARVATER ONE").fv(.stateLabel).foregroundStyle(Palette.onSurface).lineLimit(1)
            Spacer(minLength: 0)
            actions
        }
        .frame(minHeight: 52)
        .barTextSize()
    }
}

extension Masthead where Actions == EmptyView {
    init() { self.init { EmptyView() } }
}
