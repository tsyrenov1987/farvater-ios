import SwiftUI
import UIKit

/// The subscription on the main screen: whose it is and until when, the code to copy, what is left of the traffic and
/// support; once the term is over, the way to subscribe. The mobile reserve is on the "More" page. Nothing here leads to
/// a purchase outside the App Store.
struct AccountCard: View {
    let provider: Provider?
    let title: String
    /// The access code when the provider does not send one: the one in the link.
    var code: String?
    let onSubscribe: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        let now = Int64(Date().timeIntervalSince1970)
        let shown = provider.map { $0.code.isEmpty ? code : $0.code } ?? code
        VStack(alignment: .leading, spacing: 0) {
            StackingRow(spacing: 8) {
                Text(heading).fv(.title).foregroundStyle(Palette.onSurface).oneLine()
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let p = provider { Term(expire: p.expire, now: now) }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            if let p = provider {
                if let shown, !shown.isEmpty {
                    RowDivider()
                    CodeRow(code: shown)
                }
                AccountLeft(p: p)
                if p.expire != 0 && p.expire <= now {
                    RowDivider()
                    LinkRow(symbol: "creditcard", title: L("subscribe"), action: onSubscribe)
                }
                // Support is not a purchase: every build shows the provider's support page (support-url).
                if let s = p.supportURL {
                    RowDivider()
                    LinkRow(symbol: "bubble.left.and.text.bubble.right", title: L("account_support"), chevron: false) { openURL(s) }
                }
            } else {
                RowDivider()
                Text(L("account_no_provider")).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
                    .padding(.horizontal, 14).padding(.vertical, 12)
                if let shown, !shown.isEmpty {
                    RowDivider()
                    CodeRow(code: shown)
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

/// The account's group on the "More" page: the mobile reserve, a new code and the in-app subscription.
struct AccountMore: View {
    let provider: Provider?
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
            if let w = provider?.white {
                LeftRow(title: L("account_white"), a: w, note: w.spent ? L("account_white_spent") : nil)
                RowDivider()
            }
            LinkRow(symbol: "key", title: L(catalogue.code == nil ? "sub_have_code" : "code_change"), action: onCode)
            RowDivider()
            LinkRow(symbol: "creditcard", title: L("sub_title"), detail: subscription.subscribed ? L("sub_active") : nil, action: onSubscribe)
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

/// The end as a tag: the date while more than a month is left, then the days; red once it has ended or is three days
/// or less from it.
private struct Term: View {
    let expire: Int64
    let now: Int64

    var body: some View {
        let days = Int(Provider.daysLeft(expire: expire, now: now))
        let (text, urgent): (String, Bool) =
            expire == 0
            ? (L("account_forever"), false)
            : expire <= now
                ? (L("account_ended"), true)
                : days > 30
                    ? (L("account_until_short", Date(timeIntervalSince1970: TimeInterval(expire)).formatted(date: .numeric, time: .omitted)), false)
                    : (L("account_days_left", days), days <= 3)
        Text(text.uppercased()).fv(.chipLabel).lineLimit(1).fixedSize()
            .foregroundStyle(urgent ? Palette.error : Palette.primary)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .overlay(RoundedRectangle(cornerRadius: Radius.xs).strokeBorder(urgent ? Palette.error : Palette.outline, lineWidth: 1))
    }
}

/// What is left of the traffic: the month's, or the plan's, or with no cap what was used.
private struct AccountLeft: View {
    let p: Provider

    var body: some View {
        RowDivider()
        if let m = p.month {
            LeftRow(
                title: L("account_left"), a: m,
                note: m.spent ? L("account_month_spent") : m.cap > 0 ? L("account_month_reset") : nil)
        } else {
            LeftRow(title: L("account_left"), a: Provider.Allowance(used: p.used, cap: p.total, spent: p.total > 0 && p.used >= p.total), note: nil)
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

/// What is left of a cap, with its bar; with no cap, what was used.
private struct LeftRow: View {
    let title: String
    let a: Provider.Allowance
    let note: String?
    var body: some View {
        let left = max(a.cap - a.used, 0)
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(title).fv(.body).foregroundStyle(Palette.onSurface)
                        Spacer(minLength: 8)
                        figure(left)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).fv(.body).foregroundStyle(Palette.onSurface)
                        figure(left)
                    }
                }
                if a.cap > 0 {
                    let f = min(max(Double(left) / Double(a.cap), 0), 1)
                    Meter(fraction: a.spent ? 0 : f, color: a.spent || f <= 0.1 ? Palette.error : Palette.primary)
                }
                if let note { Text(note).fv(.caption).foregroundStyle(a.spent ? Palette.error : Palette.onSurfaceVariant) }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    private func figure(_ left: Int64) -> some View {
        Text(a.cap > 0 ? L("account_left_of", Fmt.bytes(left), Fmt.bytes(a.cap)) : L("account_traffic_unlimited", Fmt.bytes(a.used)))
            .fv(.metricSmall).foregroundStyle(a.spent ? Palette.error : Palette.onSurfaceVariant)
    }
}
