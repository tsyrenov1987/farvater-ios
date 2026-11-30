import SwiftUI

/// Receipts younger than this are "now" in the log.
private let freshMs: Int64 = 5 * 60_000

/// "27 paths · 4 rails" for what the switchboard runs.
func pathsAndRails(_ status: CoreStatus) -> String {
    let rails = Set(status.paths.map(\.rail)).count
    return L("paths_count", status.paths.count) + " · " + L("rails_count", rails)
}

/// The connect button for the tunnel's state: connect or try again, otherwise stop.
struct ConnectFor: View {
    let state: TunnelState
    var progress: Progress?
    let onConnect: () -> Void
    let onStop: () -> Void

    var body: some View {
        let conn = state.conn
        // A silent tunnel is still up as far as iOS knows: the way out is to stop it.
        let stops = conn == .working || conn == .on || state == .silent
        let label: String =
            switch conn {
            case .off: L("connect")
            case .working: L("abort")
            case .on: L("disconnect")
            case .failed: state == .silent ? L("disconnect") : L("retry")
            }
        let fraction: Double? =
            if conn == .working, let progress, progress.total > 0 {
                min(max(Double(progress.bytes) / Double(progress.total), 0), 1)
            } else { nil }
        ConnectButton(conn: conn, label: label, fraction: fraction, action: stops ? onStop : onConnect)
    }
}

struct StatusScreen<Links: View>: View {
    let state: TunnelState
    let status: CoreStatus
    let progress: Progress
    let catalogue: CatalogueStore
    let nowMs: Int64
    let onConnect: () -> Void
    let onStop: () -> Void
    let onCatalogue: () -> Void
    let onAll: () -> Void
    /// Under the connect button: the way to the whole log and to every path.
    @ViewBuilder let links: Links
    @State private var fairway = Fairway()
    @State private var open = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                // The masthead: the name set like a ledger's running head, the catalogue at the right.
                HStack(spacing: 8) {
                    Mark().frame(width: 22, height: 22)
                    Text(verbatim: "FARVATER ONE").fv(.stateLabel).foregroundStyle(Palette.onSurface)
                    Spacer(minLength: 0)
                    CatalogueChip(paths: catalogue.paths, action: onCatalogue)
                }
                .frame(minHeight: 52)
                .overlay(alignment: .bottom) { Rectangle().fill(Palette.onSurface).frame(height: 2) }
                StatusHero(state: state, progress: progress, fairway: fairway, onOpen: { open = true })
                links
                if state.live, !status.paths.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionHead(title: L("leading_path")) {
                            Text(pathsAndRails(status)).fv(.metricSmall).foregroundStyle(Palette.onSurfaceVariant)
                        }
                        PathCard(status: status, path: status.paths.first(where: \.leader) ?? status.ranked[0], nowMs: nowMs)
                    }
                }
                if state.live, !status.recent.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionHead(title: L("latest_receipts")) {
                            Button(action: onAll) {
                                HStack(spacing: 4) {
                                    Text(L("all").uppercased()).fv(.chipLabel)
                                    Image(systemName: "arrow.right").symbolFont(11, .semibold)
                                }
                                .frame(minHeight: 44)
                            }
                            .tint(Palette.primary)
                        }
                        ReceiptList(receipts: Array(status.recent.reversed().prefix(3)), status: status)
                    }
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
        }
        // The main action stays under the thumb, above the tab bar, whatever the screen scrolls to.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            ConnectFor(state: state, progress: progress, onConnect: onConnect, onStop: onStop).bottomBar()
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
            FairwayScreen(fairway: fairway, sea: liveSea, onClose: { open = false })
        }
    }

    private var liveSea: Sea {
        if case .on = state { return .on }
        return .proving
    }
}

private struct StatusHero: View {
    let state: TunnelState
    let progress: Progress
    let fairway: Fairway
    let onOpen: () -> Void

    var body: some View {
        switch state {
        case .off:
            // The state itself is the headline; the small label above only names what it is about.
            Hero(sea: .off, label: "VPN") {
                Text(L("state_off")).fv(.display).foregroundStyle(Palette.onSurface)
                Text(L("state_off_hint")).fv(.body).foregroundStyle(Palette.onSurfaceVariant)
            }
        case .loading:
            Hero(sea: .loading, label: L("catalogue")) {
                Text(L("state_loading")).fv(.display).foregroundStyle(Palette.onSurfaceVariant)
            }
        case .proving(let attempt, _):
            Hero(sea: .proving, label: L("hero_proving", attempt), fairway: fairway, onOpen: onOpen) { ProofCounter(progress: progress) }
        case .on(let proof, let sinceMs, let fromSaved):
            Hero(
                sea: .on, label: L("hero_on", Fmt.clock(sinceMs)), rail: proof.rail.isEmpty ? nil : proof.rail, fairway: fairway,
                onOpen: onOpen
            ) {
                Text(L("delivered_amount", Fmt.bytes(proof.bytes))).fv(.display).foregroundStyle(Palette.onSurface)
                    .minimumScaleFactor(0.6).lineLimit(1)
                Text(L("delivered_metrics", Fmt.millis(proof.ms), Fmt.millis(proof.firstByteMs))).fv(.metric)
                    .foregroundStyle(Palette.onSurfaceVariant)
                if fromSaved { Text(L("catalogue_saved_copy")).fv(.caption).foregroundStyle(Palette.tertiary) }
            }
        case .failed(let reason, let detail):
            Hero(sea: .failed, label: L("state_failed")) {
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
                    .fv(.body).foregroundStyle(Palette.onSurfaceVariant)
            }
        case .silent:
            Hero(sea: .failed, label: L("state_silent")) {
                Text(L("state_silent_hint")).fv(.body).foregroundStyle(Palette.onSurfaceVariant)
            }
        }
    }
}

/// The delivery proof as it arrives: bytes so far, out of what the server announced.
private struct ProofCounter: View {
    let progress: Progress

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(Fmt.bytes(progress.bytes)).fv(.metricLarge).foregroundStyle(Palette.onSurface).contentTransition(.numericText())
            if progress.total > 0 {
                Text(L("counter_of", Fmt.bytes(progress.total))).fv(.caption).foregroundStyle(Palette.onSurfaceVariant)
            }
        }
    }
}

struct JournalScreen<Trailing: View>: View {
    let status: CoreStatus
    let nowMs: Int64
    @ViewBuilder let trailing: Trailing

    var body: some View {
        let flows = Int(status.flows)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                ScreenHead(title: L("tab_log"), caption: flows > 0 ? L("flows_session", flows) : nil) { trailing }
                if status.recent.isEmpty {
                    EmptyNote(text: L("receipts_empty"))
                } else {
                    let newest = Array(status.recent.reversed())
                    let fresh = newest.filter { nowMs - $0.atMs < freshMs }
                    let older = newest.filter { nowMs - $0.atMs >= freshMs }
                    ForEach([(L("now"), fresh), (L("earlier"), older)].filter { !$0.1.isEmpty }, id: \.0) { title, list in
                        VStack(alignment: .leading, spacing: 8) {
                            SectionHead(title)
                            ReceiptList(receipts: list, status: status)
                        }
                    }
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
        }
    }
}

struct PathsScreen: View {
    let status: CoreStatus
    let live: Bool
    let catalogue: CatalogueStore
    let nowMs: Int64

    var body: some View {
        let showing = live && !status.paths.isEmpty
        let caption: String? =
            showing
            ? ([pathsAndRails(status)] + (catalogue.updatedMs > 0 ? [L("catalogue_updated", Fmt.clock(catalogue.updatedMs))] : []))
                .joined(separator: " · ") : nil
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                ScreenHead(L("tab_paths"), caption: caption).padding(.bottom, 8)
                if !showing {
                    EmptyNote(text: L("paths_empty"))
                } else {
                    ForEach(status.ranked) { PathCard(status: status, path: $0, nowMs: nowMs) }
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
            .animation(.spring(duration: 0.4), value: status.ranked.map(\.id))
        }
    }
}

/// First run: what "connected" means here, a sample receipt, the steps, and the two ways in: an access code, or
/// the subscription.
struct WelcomeScreen: View {
    let onCode: () -> Void
    let onSubscribe: () -> Void
    let onHow: () -> Void

    var body: some View {
        // The two ways in stay on screen; what they lead to scrolls above them.
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 8) {
                    Mark().frame(width: 28, height: 28)
                    Text(verbatim: "FARVATER ONE").fv(.stateLabel).foregroundStyle(Palette.onSurface)
                    Spacer(minLength: 0)
                }
                .padding(.bottom, 10)
                .overlay(alignment: .bottom) { Rectangle().fill(Palette.onSurface).frame(height: 2) }
                Text(L("welcome_title")).fv(.display).foregroundStyle(Palette.onSurface)
                    .fixedSize(horizontal: false, vertical: true)
                Ticket(head: L("sample_receipt"), bytes: 262_144, ms: 1_400, firstByteMs: 905, rail: "kilvater", host: "github.com")
                // The buttons below say how to start; the numbered lines say what happens next.
                VStack(alignment: .leading, spacing: 0) {
                    step("01", L("welcome_step_2"))
                    RowDivider()
                    step("02", L("welcome_step_3"))
                }
                .overlay(alignment: .top) { RowDivider() }
                VStack(alignment: .leading, spacing: 4) {
                    Text(welcomePrivacy).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
                    Link(destination: privacyURL) { arrowLabel(L("privacy"), "arrow.up.right") }
                }
                Button(action: onHow) { arrowLabel(L("how_it_works"), "arrow.right") }
            }
            .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 16)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 8) {
                Button(action: onCode) {
                    HStack {
                        Text(L("enter_code")).fv(.connectLabel)
                        Spacer(minLength: 8)
                        Image(systemName: "arrow.right").symbolFont(18, .semibold)
                    }
                    .padding(.horizontal, 20)
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .foregroundStyle(Palette.onPrimary)
                    .background(Palette.primary, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button(action: onSubscribe) {
                    Text(L("subscribe")).fv(.connectLabel).frame(maxWidth: .infinity, minHeight: 52)
                }
                .actionStyle(prominent: false)
            }
            .bottomBar()
        }
    }

    private func step(_ number: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(verbatim: number).fv(.metricMedium).foregroundStyle(Palette.primary)
            Text(text).fv(.body).foregroundStyle(Palette.onSurface).frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 14)
    }

    private func arrowLabel(_ title: String, _ symbol: String) -> some View {
        HStack(spacing: 6) {
            Text(title).fv(.label)
            Image(systemName: symbol).symbolFont(12, .semibold)
        }
        .foregroundStyle(Palette.primary)
        .frame(minHeight: 44)
    }
}

extension View {
    /// Sets an action along the bottom edge: on the page's own paper, with a short fade above so scrolled text
    /// never shows through it.
    func bottomBar() -> some View {
        padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 8)
            .background(alignment: .top) {
                VStack(spacing: 0) {
                    LinearGradient(colors: [Palette.surface.opacity(0), Palette.surface], startPoint: .top, endPoint: .bottom)
                        .frame(height: 20)
                    Palette.surface
                }
                .padding(.top, -20).ignoresSafeArea(edges: .bottom)
            }
    }
}
