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

/// First run: the compass, one line and the two ways in, an access code or the subscription. The details live
/// behind "How it works" and the privacy policy.
struct WelcomeScreen: View {
    let onCode: () -> Void
    let onSubscribe: () -> Void
    let onHow: () -> Void
    /// Height of the welcome column besides the compass, and the height left above the bottom bar.
    @State private var rest: CGFloat = 0
    @State private var visible: CGFloat = 0
    @State private var compass: CGFloat = 220

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                Masthead()
                // The hub here leads to the code: there is nothing to connect to yet.
                Compass(state: .off, status: .empty, nowMs: 0, onConnect: onCode, onStop: {}, onPaths: {})
                    .frame(maxWidth: compass).padding(.top, 4)
                Text(L("welcome_short")).fv(.headline).foregroundStyle(Palette.onSurface)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 16)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { rest = $0 - compass; fit() }
        }
        // On short screens (iPad in iPhone mode, small iPhones) the line went under the bottom bar: the compass
        // gives up height first, down to 120 pt, so the line stays in view.
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { visible = $0; fit() }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 8) {
                // Above the two ways in, never scrolled away: what Orden learns is said before any of them (5.4).
                DataNotice()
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
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 24) { links }
                    VStack(spacing: 0) { links }
                }
            }
            .bottomBar()
        }
    }

    private func fit() {
        guard rest > 0, visible > 0 else { return }
        let side = min(220, max(120, (visible - rest).rounded(.down)))
        if abs(side - compass) >= 1 { compass = side }
    }

    @ViewBuilder private var links: some View {
        Button(L("how_it_works"), action: onHow).fv(.label).foregroundStyle(Palette.primary).frame(minHeight: 44)
        Link(L("privacy"), destination: privacyURL).fv(.label).foregroundStyle(Palette.primary).frame(minHeight: 44)
    }
}

/// What Orden's service learns, said before the person signs in or buys (App Store guideline 5.4): the same as the
/// privacy policy's short version.
private struct DataNotice: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("data_title")).fv(.label).foregroundStyle(Palette.onSurface).accessibilityAddTraits(.isHeader)
            line("number", L("data_code"))
            line("iphone", L("data_device"))
            line("creditcard", L("data_purchase"))
            line("eye.slash", L("data_not"))
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: 560, alignment: .leading)
        .background(Palette.surfaceContainer, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
    }

    private func line(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).symbolFont(12, .regular).foregroundStyle(Palette.primary).frame(width: 16)
                .accessibilityHidden(true)
            Text(text).fv(.caption).foregroundStyle(Palette.onSurfaceVariant).fixedSize(horizontal: false, vertical: true)
        }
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
