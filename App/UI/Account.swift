import SwiftUI
import UIKit

/// The subscription on the main screen, read at a glance: how many days are left and how much traffic, in two large
/// figures, with the end's date and the cap under them. A tap opens the "Subscription" page. Once the term is over, the
/// way to subscribe. Nothing here leads to a purchase outside the App Store.
struct AccountCard: View {
    let provider: Provider?
    let title: String
    let onOpen: () -> Void
    let onSubscribe: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        let now = Int64(Date().timeIntervalSince1970)
        VStack(alignment: .leading, spacing: 0) {
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 12) {
                        Text(heading).fv(.body).foregroundStyle(Palette.onSurface).oneLine()
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "arrow.right").symbolFont(13, .medium).foregroundStyle(Palette.primary)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    RowDivider()
                    if let p = provider {
                        AccountFigures(p: p, now: now)
                    } else {
                        Text(L("account_no_provider")).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
                            .multilineTextAlignment(.leading).padding(.horizontal, 14).padding(.vertical, 12)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            if let p = provider {
                if p.term(now: now) == .ended {
                    RowDivider()
                    LinkRow(symbol: "creditcard", title: L("subscribe"), action: onSubscribe)
                }
                // Support is not a purchase: every build shows the provider's support page (support-url).
                if let s = p.supportURL {
                    RowDivider()
                    LinkRow(symbol: "bubble.left.and.text.bubble.right", title: L("account_support"), chevron: false) { openURL(s) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel()
    }

    private var heading: String {
        if let t = provider?.title, !t.isEmpty { return t }
        return title.isEmpty ? L("account_title") : title
    }
}

/// The two figures side by side, one under the other at the accessibility sizes. An ended term stands alone: what is
/// left of the traffic is of no use then.
private struct AccountFigures: View {
    let p: Provider
    let now: Int64
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let term = p.term(now: now)
        VStack(alignment: .leading, spacing: 0) {
            if term == .ended {
                Figure(value: L("account_ended"), caption: Fmt.date(p.expire, now: now), urgent: true)
            } else {
                let t = p.traffic
                let days = Figure(
                    value: term.text, caption: term == .forever ? nil : L("account_until_short", Fmt.date(p.expire, now: now)),
                    urgent: term.urgent)
                let traffic = Figure(
                    value: Fmt.bytes(t.cap > 0 ? t.left : t.used),
                    caption: t.cap > 0 ? L("account_left_short", Fmt.bytes(t.cap)) : L("account_used_short"),
                    urgent: t.low, share: t.cap > 0 ? t.share : nil)
                if typeSize.isAccessibilitySize {
                    days
                    RowDivider()
                    traffic
                } else {
                    HStack(alignment: .top, spacing: 0) {
                        days
                        Rectangle().fill(Palette.outlineVariant).frame(width: 1)
                        traffic
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                if let note = p.spentNote(now: now) {
                    RowDivider()
                    Text(note).fv(.bodySmall).foregroundStyle(Palette.error).multilineTextAlignment(.leading)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                }
            }
        }
    }
}

/// One large figure with what it means under it, and the share that is left as a bar.
private struct Figure: View {
    let value: String
    var caption: String?
    var urgent = false
    var share: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).fv(.headline).foregroundStyle(urgent ? Palette.error : Palette.onSurface)
                .oneLine().minimumScaleFactor(0.7)
            if let caption {
                Text(caption).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            if let share {
                Meter(fraction: share, color: urgent ? Palette.error : Palette.primary).padding(.top, 4).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension Provider.Term {
    /// "23 days", "9 years", "No end date".
    var text: String {
        switch self {
        case .forever: return L("account_forever")
        case .ended: return L("account_ended")
        case .days(let n): return L("account_days", n)
        case .years(let n): return L("account_years", n)
        }
    }

    /// Over, or three days or less from it.
    var urgent: Bool {
        switch self {
        case .ended: return true
        case .days(let n): return n <= 3
        case .forever, .years: return false
        }
    }
}

extension Provider {
    /// Which cap is used up and until when; nil while there is something left of both.
    func spentNote(now: Int64) -> String? {
        let reset = Fmt.day(Self.nextReset(now: now), "dMMMM")
        if let m = month, m.spent { return L("account_month_spent", reset) }
        if let w = white, w.spent { return L("account_white_spent", reset) }
        return nil
    }
}

/// The "Subscription" page: the end to the minute, the traffic with what was used and the day the count starts again,
/// the mobile reserve, the days, the code and support. `refresh` asks the server for the numbers as of now.
struct AccountScreen: View {
    let provider: Provider?
    let refresh: () async -> Void
    let onTraffic: () -> Void
    let onSubscribe: () -> Void
    @Environment(CatalogueStore.self) private var catalogue
    @Environment(\.openURL) private var openURL

    /// The access code: the provider's, or the one in the link.
    private var code: String? { provider.flatMap { $0.code.isEmpty ? nil : $0.code } ?? catalogue.code }

    var body: some View {
        let now = Int64(Date().timeIntervalSince1970)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let p = provider {
                    term(p, now)
                    traffic(p, now)
                } else {
                    Text(L("account_no_provider")).fv(.body).foregroundStyle(Palette.onSurfaceVariant)
                }
                RowPanel {
                    if let code, !code.isEmpty {
                        CodeRow(code: code)
                        if provider?.supportURL != nil { RowDivider() }
                    }
                    if let s = provider?.supportURL {
                        LinkRow(symbol: "bubble.left.and.text.bubble.right", title: L("account_support"), chevron: false) { openURL(s) }
                    }
                }
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 24)
        }
        .refreshable { await refresh() }
        .task { await refresh() }
    }

    private func term(_ p: Provider, _ now: Int64) -> some View {
        let term = p.term(now: now)
        return RowPanel {
            VStack(alignment: .leading, spacing: 4) {
                Text(term.text).fv(.display).foregroundStyle(term.urgent ? Palette.error : Palette.onSurface)
                    .oneLine().minimumScaleFactor(0.6)
                if term != .forever {
                    Text(L(term == .ended ? "account_ended_at" : "account_until_at", Fmt.date(p.expire, now: now), Fmt.clock(p.expire * 1000)))
                        .fv(.body).foregroundStyle(Palette.onSurfaceVariant)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14).padding(.vertical, 14)
            .accessibilityElement(children: .combine)
            if term == .ended {
                RowDivider()
                LinkRow(symbol: "creditcard", title: L("subscribe"), action: onSubscribe)
            }
        }
    }

    private func traffic(_ p: Provider, _ now: Int64) -> some View {
        let t = p.traffic
        let reset = Fmt.day(Provider.nextReset(now: now), "dMMMM")
        // Only a month's count starts again; a whole plan's does not.
        let again = p.month != nil && t.cap > 0
        return RowPanel {
            LeftRow(
                title: L(t.cap > 0 ? "account_left" : "account_used"), a: t,
                note: again ? L(t.spent ? "account_month_spent" : "account_month_reset", reset) : nil)
            if t.cap > 0 {
                RowDivider()
                HStack(spacing: 12) {
                    Text(L("account_used")).fv(.body).foregroundStyle(Palette.onSurface).frame(maxWidth: .infinity, alignment: .leading)
                    Text(Fmt.bytes(t.used)).fv(.metric).foregroundStyle(Palette.onSurfaceVariant)
                }
                .padding(.horizontal, 14).padding(.vertical, 10).frame(minHeight: 48)
                .accessibilityElement(children: .combine)
            }
            if let w = p.white {
                RowDivider()
                LeftRow(title: L(w.cap > 0 ? "account_white" : "account_white_used"), a: w, note: w.spent ? L("account_white_spent", reset) : nil)
            }
            RowDivider()
            LinkRow(symbol: "chart.bar.xaxis", title: L("account_by_day"), action: onTraffic)
        }
    }
}

/// The account's group on the "More" page: the "Subscription" page, a new code and the in-app subscription.
struct AccountMore: View {
    let provider: Provider?
    let onOpen: () -> Void
    let onCode: () -> Void
    let onSubscribe: () -> Void
    /// The account was deleted on Orden's server: the app forgets the code.
    let onDeleted: () async -> Void
    @Environment(SubscriptionStore.self) private var subscription
    @Environment(CatalogueStore.self) private var catalogue
    @Environment(\.openURL) private var openURL
    @State private var asking = false
    @State private var deleting = false
    @State private var failed = false
    @State private var notFromApp = false

    var body: some View {
        RowPanel {
            if provider != nil || catalogue.present {
                LinkRow(
                    symbol: "person.text.rectangle", title: L("account_title"),
                    detail: provider?.term(now: Int64(Date().timeIntervalSince1970)).text, action: onOpen)
                RowDivider()
            }
            LinkRow(symbol: "key", title: L(catalogue.code == nil ? "sub_have_code" : "code_change"), action: onCode)
            RowDivider()
            LinkRow(symbol: "creditcard", title: L("sub_appstore"), detail: subscription.subscribed ? L("sub_active") : nil, action: onSubscribe)
            // App Store 5.1.1(v): an account made in the app can be deleted in the app.
            if let code = catalogue.code {
                RowDivider()
                LinkRow(symbol: "trash", title: L("delete_title"), detail: deleting ? L("delete_busy") : nil, chevron: false) {
                    if !deleting { asking = true }
                }
                .foregroundStyle(Palette.error)
                .confirmationDialog(L("delete_title"), isPresented: $asking, titleVisibility: .visible) {
                    Button(L("delete_confirm"), role: .destructive) { delete(code) }
                    Button(L("abort"), role: .cancel) {}
                } message: {
                    Text(L(subscription.subscribed ? "delete_text_sub" : "delete_text"))
                }
                .alert(L("delete_failed"), isPresented: $failed) {
                    Button(L("ok"), role: .cancel) {}
                } message: {
                    Text(L("delete_failed_text"))
                }
                .alert(L("delete_title"), isPresented: $notFromApp) {
                    if let s = provider?.supportURL { Button(L("account_support")) { openURL(s) } }
                    Button(L("ok"), role: .cancel) {}
                } message: {
                    Text(L("delete_not_app"))
                }
            }
        }
    }

    private func delete(_ code: String) {
        deleting = true
        Task {
            switch await AccountDeletion.request(code: code) {
            case .deleted:
                await onDeleted()
            case .notFromApp: notFromApp = true
            case .failed: failed = true
            }
            deleting = false
        }
    }
}

/// The account's code, copied with one tap: what support asks for first.
private struct CodeRow: View {
    let code: String
    @State private var copied = false

    var body: some View {
        StackingRow(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("code_title")).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
                Text(code).fv(.metric).foregroundStyle(Palette.onSurface).lineLimit(1).minimumScaleFactor(0.6).textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                // Local only and gone after a while: no Handoff to other devices.
                UIPasteboard.general.setItems(
                    [[UIPasteboard.typeAutomatic: code]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                copied = true
            } label: {
                Label(copied ? L("account_code_copied") : L("key_copy"), systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .actionStyle(prominent: !copied).tint(Palette.primary).fv(.label)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .sensoryFeedback(.success, trigger: copied) { _, new in new }
    }
}

/// What is left of a cap, large, with its bar; with no cap, what was used.
private struct LeftRow: View {
    let title: String
    let a: Provider.Allowance
    let note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
            // The figure and its cap on one line, the cap under it when the text is large.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) { figures }
                VStack(alignment: .leading, spacing: 2) { figures }
            }
            if a.cap > 0 { Meter(fraction: a.share, color: a.low ? Palette.error : Palette.primary).accessibilityHidden(true) }
            if let note { Text(note).fv(.bodySmall).foregroundStyle(a.spent ? Palette.error : Palette.onSurfaceVariant) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var figures: some View {
        Text(Fmt.bytes(a.cap > 0 ? a.left : a.used)).fv(.headline).foregroundStyle(a.low ? Palette.error : Palette.onSurface)
        Text(a.cap > 0 ? L("account_of", Fmt.bytes(a.cap)) : L("account_no_limit")).fv(.body).foregroundStyle(Palette.onSurfaceVariant)
    }
}
