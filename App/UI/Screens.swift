import SwiftUI

/// Receipts younger than this are "now" in the log.
private let freshMs: Int64 = 5 * 60_000

/// "27 paths · 4 rails" for what the switchboard runs.
func pathsAndRails(_ status: CoreStatus) -> String {
    let rails = Set(status.paths.map(\.rail)).count
    return L("paths_count", status.paths.count) + " · " + L("rails_count", rails)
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
