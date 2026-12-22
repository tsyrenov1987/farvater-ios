#if ORDEN_CODE
    import SwiftUI

    /// "Will it work on this network?": the first screen, before any account, code or purchase, and the same check
    /// later from the More page. The compass here is the measurement itself: one ray per route, as long as what
    /// arrived of the 256 KB. The VPN stays off throughout.
    struct CheckScreen: View {
        /// The signed-in person's saved catalogue, for a network where Orden's server does not answer.
        var saved: String?
        /// nil when the screen is pushed: the page has its Back bar instead of the masthead.
        var onMore: (() -> Void)?
        let onCode: () -> Void
        let onSubscribe: () -> Void
        /// The signed-in person's way on; nil on the first run.
        var onConnect: (() -> Void)?
        let onRoutes: () -> Void

        @Environment(RouteCheck.self) private var check
        @Environment(SubscriptionStore.self) private var store
        @Environment(\.dynamicTypeSize) private var typeSize
        /// Height of the column besides the compass, and the height left above the bottom bar.
        @State private var rest: CGFloat = 0
        @State private var visible: CGFloat = 0
        @State private var side: CGFloat = 300

        /// At these text sizes a bottom bar would cover the page: the buttons end the column instead, and the compass,
        /// itself a button, waits for the check, so that what the check tells the server is read before either.
        private var large: Bool { typeSize.isAccessibilitySize }

        var body: some View {
            ScrollView {
                VStack(spacing: 16) {
                    if let onMore {
                        Masthead {
                            Button(action: onMore) {
                                Image(systemName: "ellipsis").symbolFont(20, .semibold).rotationEffect(.degrees(90))
                                    .foregroundStyle(Palette.onSurface)
                                    .frame(width: 48, height: 48).contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(L("more"))
                        }
                    }
                    if !large || check.phase != .idle {
                        Compass(
                            state: .off, status: check.status,
                            progress: Progress(bytes: Int64(check.finished), total: Int64(check.results.count)),
                            check: check.working, nowMs: 0, onConnect: start, onStop: check.stop,
                            onPaths: { if !check.results.isEmpty { onRoutes() } }
                        )
                        .frame(maxWidth: side)
                        // VoiceOver has the same button in the bar, after what the check tells the server.
                        .accessibilityHidden(check.phase == .idle)
                    }
                    words
                    if !check.results.isEmpty { top }
                    if large { VStack(spacing: 8) { actions } }
                }
                .frame(maxWidth: 560)
                .padding(.horizontal, 20).padding(.bottom, 16)
                .frame(maxWidth: .infinity)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { rest = $0 - side; fit() }
            }
            // The button at the end of a long column starts the check, whose progress is at the top.
            .id(large && check.phase == .idle)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { visible = $0; fit() }
            .safeAreaInset(edge: .bottom, spacing: 0) { if !large { VStack(spacing: 8) { actions }.bottomBar() } }
            .animation(.spring(duration: 0.4), value: check.phase)
            .task { await check.watch() }
        }

        private func start() { check.start(saved: saved) }

        /// On short screens the question must stay above the bottom bar: the compass gives up its height first. Once
        /// the check runs the compass keeps its size, and the list below it scrolls.
        private func fit() {
            guard !large, rest > 0, visible > 0, check.phase == .idle else { return }
            let new = min(300, max(150, (visible - rest).rounded(.down)))
            if abs(new - side) >= 1 { side = new }
        }

        // MARK: What happened

        private var words: some View {
            VStack(spacing: 8) {
                switch check.phase {
                case .idle:
                    headline(L("check_title"))
                    lead(L(saved == nil ? "check_lead" : "check_lead_saved"))
                case .loading:
                    headline(L("check_loading"))
                case .running:
                    headline(L("check_running", check.finished, check.results.count))
                case .done where check.asked == 0:
                    // Every attempt was held back before its first byte: nothing is known about this network.
                    headline(L("check_unasked_title"))
                    lead(L("check_unasked_lead"))
                case .done:
                    Text(place.uppercased()).fv(.stateLabel).foregroundStyle(check.delivered > 0 ? Palette.success : Palette.error)
                    headline(L("check_result", check.delivered, check.asked))
                    if let best = check.best {
                        lead(L("check_best", Fmt.bytes(Int64(best.bytes)), Fmt.millis(best.ms)))
                    } else {
                        // Cut off or crawling is not silence, and is said so.
                        let why = L(check.results.contains { $0.bytes > 0 } ? "check_cut" : "check_nothing")
                        lead(onConnect == nil ? why + " " + L("check_wait") : why)
                    }
                case .unavailable:
                    headline(L("check_unavailable"))
                    lead(L("check_unavailable_lead"))
                case .offline:
                    headline(L("check_offline"))
                    lead(L("check_offline_lead"))
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
        }

        /// Where and when: a result says nothing about any other network or hour.
        private var place: String {
            let net =
                switch check.net {
                case .wifi: L("net_wifi")
                case .mobile: L("net_mobile")
                case .other: L("net_other")
                }
            guard let at = check.checkedAt else { return net }
            return L("check_when", net, Fmt.clock(Int64(at.timeIntervalSince1970 * 1000)))
        }

        private func headline(_ text: String) -> some View {
            Text(text).fv(.headline).foregroundStyle(Palette.onSurface).monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
        }

        private func lead(_ text: String) -> some View {
            Text(text).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant).fixedSize(horizontal: false, vertical: true)
        }

        private var top: some View {
            VStack(alignment: .leading, spacing: 8) {
                RouteRows(results: Array(RouteCheck.sorted(check.results).prefix(3)), titles: RouteCheck.titles(check.results))
                Button(action: onRoutes) {
                    HStack(spacing: 6) {
                        Text(L("check_all", check.results.count)).fv(.label)
                        Image(systemName: "chevron.right").symbolFont(12, .semibold).accessibilityHidden(true)
                    }
                    .foregroundStyle(Palette.primary).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }

        // MARK: What to do next

        @ViewBuilder private var actions: some View {
            switch check.phase {
            case .idle:
                // Above the button, never scrolled away: what the check tells the server is said before it runs (5.4).
                Text(L(saved == nil ? "check_privacy" : "check_privacy_saved")).fv(.caption).foregroundStyle(Palette.onSurfaceVariant)
                    .frame(maxWidth: 560, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                filled(L("check_button"), action: start)
                if onConnect == nil { link(L("sub_have_code"), action: onCode) }
            case .loading, .running:
                outline(L("check_stop"), action: check.stop)
            case .done where check.delivered > 0:
                if let onConnect {
                    filled(L("connect"), action: onConnect)
                    link(L("reach_again"), action: start)
                } else {
                    filled(L("check_subscribe"), detail: price, action: onSubscribe)
                    links { link(L("reach_again"), action: start); link(L("sub_have_code"), action: onCode) }
                }
            case .done, .offline:
                filled(L("reach_again"), action: start)
                if onConnect == nil { link(L("sub_have_code"), action: onCode) }
            case .unavailable:
                filled(L("reach_again"), action: start)
                if onConnect == nil {
                    links { link(L("subscribe"), action: onSubscribe); link(L("sub_have_code"), action: onCode) }
                }
            }
        }

        /// The App Store's own price; left out until it is known.
        private var price: String? {
            store.products.first { $0.subscription?.subscriptionPeriod.unit == .month }.map { L("check_price", $0.displayPrice) }
        }

        private func filled(_ title: String, detail: String? = nil, action: @escaping () -> Void) -> some View {
            Button(action: action) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).fv(.connectLabel)
                        if let detail { Text(detail).fv(.caption) }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    Image(systemName: "arrow.right").symbolFont(18, .semibold).accessibilityHidden(true)
                }
                .padding(.horizontal, 20).padding(.vertical, 8)
                .frame(maxWidth: 560, minHeight: 60)
                .foregroundStyle(Palette.onPrimary)
                .background(Palette.primary, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }

        private func outline(_ title: String, action: @escaping () -> Void) -> some View {
            Button(action: action) { Text(title).fv(.connectLabel).frame(maxWidth: 560, minHeight: 52) }.actionStyle(prominent: false)
        }

        private func link(_ title: String, action: @escaping () -> Void) -> some View {
            TextLink(title: title, action: action).fv(.label).foregroundStyle(Palette.primary)
        }

        private func links(@ViewBuilder _ content: () -> some View) -> some View {
            let both = content()
            return ViewThatFits(in: .horizontal) {
                HStack(spacing: 24) { both }
                VStack(spacing: 0) { both }
            }
        }
    }

    /// Every route of the check, what arrived whole first.
    struct CheckRoutesScreen: View {
        @Environment(RouteCheck.self) private var check

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ScreenHead(L("check_routes"), caption: L("check_result", check.delivered, check.asked))
                    Text(check.leftOut > 0 && !check.working ? L("check_routes_lead") + " " + L("check_routes_left") : L("check_routes_lead"))
                        .fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
                        .fixedSize(horizontal: false, vertical: true)
                    RouteRows(results: RouteCheck.sorted(check.results), titles: RouteCheck.titles(check.results))
                }
                .frame(maxWidth: 560)
                .padding(.horizontal, 20).padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }
            // The check's own screen stops watching the network once this page covers it.
            .task { await check.watch() }
        }
    }

    private struct RouteRows: View {
        let results: [RouteResult]
        let titles: [String: String]

        var body: some View {
            VStack(spacing: 0) {
                ForEach(Array(results.enumerated()), id: \.element.id) { i, r in
                    if i > 0 { Rectangle().fill(Palette.outlineVariant).frame(height: 1) }
                    row(r)
                }
            }
            .padding(.horizontal, 14)
            .panel()
        }

        private func row(_ r: RouteResult) -> some View {
            HStack(spacing: 10) {
                if r.done && !r.unasked { Marker(ok: r.ok) } else { QuietMarker() }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        title(r)
                        Spacer(minLength: 8)
                        amount(r)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        title(r)
                        amount(r)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.vertical, 12)
            .accessibilityElement(children: .combine)
        }

        private func title(_ r: RouteResult) -> some View {
            Text(titles[r.id] ?? "").fv(.label).foregroundStyle(Palette.onSurface)
        }

        private func amount(_ r: RouteResult) -> some View {
            Text(Self.amount(r)).fv(.metricSmall).foregroundStyle(r.done && !r.ok && !r.unasked ? Palette.error : Palette.onSurfaceVariant)
        }

        static func amount(_ r: RouteResult) -> String {
            let got = Fmt.bytes(Int64(r.bytes))
            if !r.done { return "…" }
            if r.unasked { return L("check_unasked") }
            if r.ok { return got + " · " + Fmt.millis(r.ms) }
            return r.bytes > 0 ? L("check_partial", got, Fmt.bytes(Int64(RouteCheck.size))) : L("check_no_answer")
        }
    }

    extension RouteCheck {
        /// "Germany 2 · Kilvater · CDN" for each route: where it comes out, with the server's number when the country has
        /// several, and how it travels. Routes alike in all of that are numbered at the end.
        nonisolated static func titles(_ results: [RouteResult], locale: Locale = Fmt.uiLocale) -> [String: String] {
            var servers: [String: [String]] = [:]
            for r in results where !r.server.isEmpty && servers[r.exit]?.contains(r.server) != true { servers[r.exit, default: []].append(r.server) }
            func name(_ r: RouteResult) -> String {
                var place = r.exit.isEmpty ? nil : locale.localizedString(forRegionCode: r.exit)
                if let all = servers[r.exit], all.count > 1, let n = all.firstIndex(of: r.server) { place = place.map { "\($0) \(n + 1)" } }
                return [place, railNames[r.rail] ?? r.rail, r.cdn ? "CDN" : nil].compactMap { $0 }.joined(separator: " · ")
            }
            let alike = Dictionary(grouping: results, by: name)
            var out: [String: String] = [:]
            for (title, routes) in alike {
                for (i, r) in routes.enumerated() { out[r.id] = routes.count > 1 ? "\(title) \(i + 1)" : title }
            }
            return out
        }
    }
#endif
