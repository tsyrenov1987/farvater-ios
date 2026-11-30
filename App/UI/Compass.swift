import SwiftUI

/// The rose of paths: one ray for each path the switchboard runs, its length the share it delivered, the leader on
/// top in green. The middle is the connect button. Before the tunnel is up the rose is an empty dashed dial.
struct Compass: View {
    let state: TunnelState
    let status: CoreStatus
    var progress: Progress?
    let nowMs: Int64
    let onConnect: () -> Void
    let onStop: () -> Void
    /// A tap on the rose itself: every path.
    let onPaths: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let live = state.live && !status.paths.isEmpty
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let hub = side * 0.17
            ZStack {
                Button(action: onPaths) {
                    ZStack {
                        Canvas { ctx, size in drawDial(ctx, size: size, hub: hub, live: live) }
                        if state.conn == .working && !reduced { Sweep(hub: hub) }
                    }
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(!live)
                .accessibilityLabel(L("tab_paths"))
                .accessibilityValue(live ? pathsAndRails(status) : "")
                Hub(state: state, progress: progress, onConnect: onConnect, onStop: onStop)
                    .frame(width: hub * 2, height: hub * 2)
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .animation(reduced ? nil : .smooth(duration: 0.5), value: status.paths.map(\.delivMean))
    }

    /// Rings, the bearing ticks and, once the paths are known, one ray each.
    private func drawDial(_ ctx: GraphicsContext, size: CGSize, hub: CGFloat, live: Bool) {
        let c = CGPoint(x: size.width / 2, y: size.height / 2)
        let r = min(size.width, size.height) / 2 - 18
        let off = state.conn == .off || state.conn == .failed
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
            let p0 = point(c, r: r, a: a)
            let p1 = point(c, r: r - (long ? 9 : 4), a: a)
            var tick = Path()
            tick.move(to: p0)
            tick.addLine(to: p1)
            ctx.stroke(tick, with: .color(long ? Palette.onSurfaceVariant : Palette.outline), lineWidth: long ? 1.5 : 1)
        }
        let north = Text(verbatim: "N").font(Font(FvStyle.chipLabel.font(.large))).foregroundColor(Palette.onSurfaceVariant)
        ctx.draw(north, at: CGPoint(x: c.x, y: c.y - r - 4), anchor: .bottom)
        guard live else { return }
        let paths = Array(status.ranked.prefix(36))
        let best = max(paths.map(\.delivMean).max() ?? 0, 0.0001)
        let inner = hub + 8
        for (i, p) in paths.enumerated() {
            let a = Double(i) / Double(paths.count) * 2 * .pi - .pi / 2
            let mood = status.mood(p, nowMs: nowMs)
            let share = p.receipts > 0 ? max(p.delivMean / best, 0.14) : 0.1
            let len = mood == .benched ? 0.16 : share
            let p0 = point(c, r: inner, a: a)
            let p1 = point(c, r: inner + (r - 6 - inner) * len, a: a)
            var ray = Path()
            ray.move(to: p0)
            ray.addLine(to: p1)
            let (color, width, dash): (Color, CGFloat, [CGFloat]) =
                switch mood {
                case .leading: (Palette.success, 4, [])
                case .scouting: (Palette.tertiary, 2, [])
                case .reserve: (Palette.primary.opacity(p.receipts > 0 ? 0.8 : 0.4), 2, [])
                case .benched: (Palette.error, 2, [2, 3])
                }
            ctx.stroke(ray, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, dash: dash))
            if mood == .leading {
                ctx.fill(Path(ellipseIn: CGRect(x: p1.x - 5, y: p1.y - 5, width: 10, height: 10)), with: .color(Palette.success))
            }
        }
    }

    private func point(_ c: CGPoint, r: CGFloat, a: Double) -> CGPoint {
        CGPoint(x: c.x + r * CGFloat(cos(a)), y: c.y + r * CGFloat(sin(a)))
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
    var progress: Progress?
    let onConnect: () -> Void
    let onStop: () -> Void

    var body: some View {
        let conn = state.conn
        let stops = conn == .working || conn == .on || state == .silent
        let (word, label): (String, String) =
            switch conn {
            case .off: (L("hub_start"), L("connect"))
            case .working: (L("hub_stop"), L("abort"))
            case .on: (L("hub_stop"), L("disconnect"))
            case .failed: state == .silent ? (L("hub_stop"), L("disconnect")) : (L("hub_retry"), L("retry"))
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
                        Image(systemName: stops ? "stop.fill" : conn == .failed ? "arrow.clockwise" : "power").symbolFont(18, .semibold)
                    }
                }
                .foregroundStyle(ink)
                .padding(8)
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

/// Under the rose: what the tunnel is doing in one headline, and a line of figures or what to do next.
struct StateLine: View {
    let state: TunnelState
    let progress: Progress

    var body: some View {
        let (tone, label): (Color, String) =
            switch state {
            case .off: (Palette.onSurfaceVariant, "VPN")
            case .loading: (Palette.tertiary, L("catalogue"))
            case .proving(let attempt, _): (Palette.tertiary, L("hero_proving", attempt))
            case .on(_, let sinceMs, _): (Palette.success, L("hero_on", Fmt.clock(sinceMs)))
            case .failed: (Palette.error, L("state_failed"))
            case .silent: (Palette.error, L("state_silent"))
            }
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Rectangle().fill(tone).frame(width: 8, height: 8)
                Text(label.uppercased()).fv(.stateLabel).foregroundStyle(tone).lineLimit(1)
                if case .on(let proof, _, _) = state, !proof.rail.isEmpty { RailTag(rail: proof.rail) }
            }
            content
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var content: some View {
        switch state {
        case .off:
            Text(L("state_off")).fv(.headline).foregroundStyle(Palette.onSurface)
            Text(L("state_off_hint")).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
        case .loading:
            Text(L("state_loading")).fv(.headline).foregroundStyle(Palette.onSurfaceVariant)
        case .proving:
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(Fmt.bytes(progress.bytes)).fv(.metricLarge).foregroundStyle(Palette.onSurface).contentTransition(.numericText())
                if progress.total > 0 {
                    Text(L("counter_of", Fmt.bytes(progress.total))).fv(.caption).foregroundStyle(Palette.onSurfaceVariant)
                }
            }
        case .on(let proof, _, let fromSaved):
            Text(L("delivered_amount", Fmt.bytes(proof.bytes))).fv(.headline).foregroundStyle(Palette.onSurface)
                .minimumScaleFactor(0.6).lineLimit(1)
            Text(L("delivered_metrics", Fmt.millis(proof.ms), Fmt.millis(proof.firstByteMs))).fv(.metricSmall)
                .foregroundStyle(Palette.onSurfaceVariant)
            if fromSaved { Text(L("catalogue_saved_copy")).fv(.caption).foregroundStyle(Palette.tertiary) }
        case .failed(let reason, let detail):
            let (title, hint): (String, String) =
                switch reason {
                case .noCatalogue: (L("fail_no_catalogue"), L("fail_no_catalogue_hint"))
                case .catalogue: (L("fail_catalogue"), L("fail_catalogue_hint"))
                case .permission: (L("fail_permission"), L("fail_permission_hint"))
                case .establish: (L("fail_establish"), L("fail_establish_hint"))
                case .tunnel: (L("fail_tunnel"), L("fail_tunnel_hint"))
                case .coreDied: (L("fail_core"), L("fail_core_hint"))
                }
            // The core's own message is left out on purpose: it can carry addresses, and screenshots travel.
            let because = reason == .catalogue ? CatalogueProblem(error: detail)?.reason : nil
            Text(title).fv(.headline).foregroundStyle(Palette.onSurface)
            Text([because.map { $0.prefix(1).uppercased() + $0.dropFirst() + "." }, hint].compactMap { $0 }.joined(separator: " "))
                .fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
        case .silent:
            Text(L("state_silent_hint")).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
        }
    }
}

/// The one screen: the rose with its button, the account right under it, then the rest of the app's pages.
struct HomeScreen<Account: View, More: View>: View {
    let state: TunnelState
    let status: CoreStatus
    let progress: Progress
    let nowMs: Int64
    let onConnect: () -> Void
    let onStop: () -> Void
    let onPaths: () -> Void
    let onSites: () -> Void
    let onLog: () -> Void
    @ViewBuilder let account: Account
    @ViewBuilder let more: More
    @State private var fairway = Fairway()
    @State private var open = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 8) {
                    Mark().frame(width: 22, height: 22)
                    Text(verbatim: "FARVATER ONE").fv(.stateLabel).foregroundStyle(Palette.onSurface).lineLimit(1)
                    Spacer(minLength: 0)
                    Pill(symbol: "globe", title: L("tab_sites"), action: onSites)
                    Pill(symbol: "receipt", title: L("tab_log"), action: onLog)
                }
                .frame(minHeight: 52)
                Compass(
                    state: state, status: status, progress: progress, nowMs: nowMs, onConnect: onConnect, onStop: onStop,
                    onPaths: onPaths
                )
                .frame(maxWidth: 340)
                .frame(maxWidth: .infinity)
                StateLine(state: state, progress: progress)
                account
                RowPanel {
                    LinkRow(symbol: "arrow.triangle.branch", title: L("tab_paths"), detail: state.live ? pathsAndRails(status) : nil, action: onPaths)
                    if state.live {
                        RowDivider()
                        LinkRow(symbol: "point.topleft.down.to.point.bottomright.curvepath", title: L("fairway")) { open = true }
                    }
                }
                more
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
        }
        .onChange(of: status, initial: true) { if state.live { fairway.feed(status) } }
        .onChange(of: state.live) {
            if !state.live { open = false }
            #if DEBUG
                // -fairway YES opens the live chart full screen once the tunnel is up, for recordings on the simulator.
                if state.live, UserDefaults.standard.bool(forKey: "fairway") { open = true }
            #endif
        }
        .fullScreenCover(isPresented: $open) {
            FairwayScreen(fairway: fairway, sea: state.isOn ? .on : .proving, onClose: { open = false })
        }
    }
}

/// A small outlined button in the masthead; at accessibility sizes only its symbol, so the name keeps its line.
private struct Pill: View {
    let symbol: String
    let title: String
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).symbolFont(12, .semibold)
                if !typeSize.isAccessibilitySize { Text(title.uppercased()).fv(.chipLabel).lineLimit(1) }
            }
            .foregroundStyle(Palette.primary)
            .padding(.horizontal, 10).frame(minWidth: 44, minHeight: 44)
            .overlay(RoundedRectangle(cornerRadius: Radius.sm).strokeBorder(Palette.outline, lineWidth: 1).frame(height: 30))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}
