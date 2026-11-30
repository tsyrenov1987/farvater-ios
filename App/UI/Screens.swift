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
        ConnectButton(conn: conn, label: label, action: stops ? onStop : onConnect)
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
                HStack(spacing: 8) {
                    Text(verbatim: "Farvater One").fv(.appTitle).foregroundStyle(Palette.onSurface)
                    Spacer(minLength: 0)
                    CatalogueChip(paths: catalogue.paths, action: onCatalogue)
                }
                .frame(minHeight: 56)
                StatusHero(state: state, progress: progress, fairway: fairway, onOpen: { open = true })
                ConnectFor(state: state, onConnect: onConnect, onStop: onStop)
                links
                if state.live, !status.paths.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionHead(title: L("leading_path")) {
                            Text(pathsAndRails(status)).fv(.caption).foregroundStyle(Palette.onSurfaceVariant)
                        }
                        PathCard(status: status, path: status.paths.first(where: \.leader) ?? status.ranked[0], nowMs: nowMs)
                    }
                }
                if state.live, !status.recent.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionHead(title: L("latest_receipts")) {
                            Button(action: onAll) {
                                HStack(spacing: 2) {
                                    Text(L("all")).fv(.label)
                                    Image(systemName: "chevron.right").symbolFont(12, .semibold)
                                }
                            }
                            .tint(Palette.primary)
                        }
                        ReceiptList(receipts: Array(status.recent.reversed().prefix(3)), status: status)
                    }
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 24)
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
            Hero(sea: .off, label: L("state_off")) {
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
        if progress.total > 0 {
            ProgressView(value: min(max(Double(progress.bytes) / Double(progress.total), 0), 1))
                .tint(Palette.primary).padding(.top, 4)
                .animation(.spring(duration: 0.3), value: progress.bytes)
        } else {
            ProgressView().progressViewStyle(.linear).tint(Palette.primary).padding(.top, 4)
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
            .padding(.horizontal, 16).padding(.bottom, 24)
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
            .padding(.horizontal, 16).padding(.bottom, 24)
            .animation(.spring(duration: 0.4), value: status.ranked.map(\.id))
        }
    }
}

/// First run: what "connected" means here, a sample receipt, three steps, and the two ways in: an access code, or
/// the subscription.
struct WelcomeScreen: View {
    let onCode: () -> Void
    let onSubscribe: () -> Void
    let onHow: () -> Void

    var body: some View {
        // The two ways in stay on screen; what they lead to scrolls above them.
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Mark().frame(width: 64, height: 64)
                Text(L("welcome_title")).fv(.headline).foregroundStyle(Palette.onSurface)
                Ticket(head: L("sample_receipt"), bytes: 262_144, ms: 1_400, firstByteMs: 905, rail: "kilvater", host: "github.com")
                // The buttons below say how to start; the steps say what happens next.
                VStack(alignment: .leading, spacing: 16) {
                    step("chart.xyaxis.line", L("welcome_step_2"))
                    step("receipt", L("welcome_step_3"))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(welcomePrivacy).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
                    Link(L("privacy"), destination: privacyURL).fv(.label).tint(Palette.primary)
                }
                Button(L("how_it_works"), action: onHow).fv(.label).tint(Palette.primary)
            }
            .padding(.horizontal, 16).padding(.top, 24).padding(.bottom, 16)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 8) {
                Button(action: onCode) {
                    Label(L("enter_code"), systemImage: "key").fv(.connectLabel)
                        .frame(maxWidth: .infinity, minHeight: 56)
                }
                .actionStyle(prominent: true).tint(Palette.primary).foregroundStyle(Palette.onPrimary)
                .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                Button(action: onSubscribe) {
                    Text(L("subscribe")).fv(.connectLabel).frame(maxWidth: .infinity, minHeight: 56)
                }
                .actionStyle(prominent: false).tint(Palette.primary)
                .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 8)
            // Solid under the glass button, fading out above it, so scrolled text never shows through.
            .background(alignment: .top) {
                VStack(spacing: 0) {
                    LinearGradient(colors: [Palette.surface.opacity(0), Palette.surface], startPoint: .top, endPoint: .bottom)
                        .frame(height: 24)
                    Palette.surface
                }
                .padding(.top, -24).ignoresSafeArea(edges: .bottom)
            }
        }
    }

    private func step(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).symbolFont(18, .semibold)
                .foregroundStyle(Palette.onSecondaryContainer)
                .frame(width: 40, height: 40)
                .background(Palette.secondaryContainer, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            Text(text).fv(.body).foregroundStyle(Palette.onSurface).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
