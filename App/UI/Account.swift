import CoreImage.CIFilterBuiltins
import LocalAuthentication
import SwiftUI
import UIKit

/// The subscription on the main screen, as Kilvater One's card on Android: whose it is and until when, the provider's
/// notice, the code to copy, what is left of the traffic, then renewal, support and the invite. The mobile reserve,
/// the key and the provider's site are on the "More" page. Links to a purchase (renewal, the invite, the notice's
/// button) show only where the rules allow it (`PayLink`); support is always there.
struct AccountCard: View {
    let provider: Provider?
    let title: String
    /// The access code when the provider does not send one: the one in the link.
    var code: String?
    let onInvite: (URL) -> Void
    @State private var payLink = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        let now = Int64(Date().timeIntervalSince1970)
        let shown = provider.map { $0.code.isEmpty ? code : $0.code } ?? code
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(heading).fv(.title).foregroundStyle(Palette.onSurface).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let p = provider { Term(expire: p.expire, now: now) }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            if let p = provider {
                if PayLink.showsNotice(p, payLink: payLink) {
                    RowDivider()
                    Notice(p: p, payLink: payLink).padding(10)
                }
                if let shown, !shown.isEmpty {
                    RowDivider()
                    CodeRow(code: shown)
                }
                AccountLeft(p: p)
                if let renew {
                    RowDivider()
                    LinkRow(symbol: "arrow.clockwise.circle", title: L("account_renew"), chevron: false) { openURL(renew) }
                }
                // Support is not a purchase: every build shows the provider's support page (support-url).
                if let s = p.supportURL {
                    RowDivider()
                    LinkRow(symbol: "bubble.left.and.text.bubble.right", title: L("account_support"), chevron: false) { openURL(s) }
                }
                if payLink, let invite = p.inviteURL {
                    RowDivider()
                    LinkRow(symbol: "qrcode", title: L("account_invite"), detail: p.inviteDays > 0 ? L("account_invite_days", p.inviteDays) : nil) {
                        onInvite(invite)
                    }
                }
                // The provider's note can be a payment pitch ("pay on our site"): it goes with the renewal button. A
                // provider that sends the code and the month's count has said in them what the note says.
                if payLink && p.month == nil && p.code.isEmpty && !p.announce.isEmpty {
                    RowDivider()
                    Text(p.announce).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant).padding(.horizontal, 14).padding(.vertical, 12)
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
        .task { payLink = await PayLink.allowed() }
    }

    private var heading: String {
        if let t = provider?.title, !t.isEmpty { return t }
        return title.isEmpty ? L("account_title") : title
    }

    /// The renewal once the end is near (no earlier than [renewDays] before it); the notice's own button may already
    /// lead to it, and one button for it is enough.
    private var renew: URL? {
        guard payLink, let p = provider, p.expire != 0,
            Provider.daysLeft(expire: p.expire, now: Int64(Date().timeIntervalSince1970)) <= Self.renewDays
        else { return nil }
        let inNotice = !p.infoText.isEmpty && !p.infoButtonText.isEmpty && p.renewURL == p.infoButtonURL
        return inNotice ? nil : p.renewURL
    }

    static let renewDays: Int64 = 14
}

/// The account's group on the "More" page: the mobile reserve, a new code, the key after the unlock, the provider's
/// site and the in-app subscription.
struct AccountMore: View {
    let source: String
    let provider: Provider?
    let onCode: () -> Void
    let onSubscribe: () -> Void
    /// The account was deleted on Orden's server: the app forgets the code.
    let onDeleted: () async -> Void
    @Environment(SubscriptionStore.self) private var subscription
    @Environment(CatalogueStore.self) private var catalogue
    @Environment(\.openURL) private var openURL
    @State private var payLink = false
    @State private var key = false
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
            LinkRow(symbol: "key", title: L("code_change"), action: onCode)
            if !source.isEmpty && !key {
                RowDivider()
                LinkRow(symbol: "lock", title: L("key_show")) { Task { key = await KeyCard.unlock() } }
            }
            if !source.isEmpty && key { KeyCard(key: source) { key = false }.padding(10) }
            if payLink, let site = provider?.webURL {
                RowDivider()
                LinkRow(symbol: "safari", title: L("account_site"), chevron: false) { openURL(site) }
            }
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
        .task { payLink = await PayLink.allowed() }
        // Hidden again whenever the app leaves the screen.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in key = false }
    }

    private func delete(_ code: String) {
        deleting = true
        Task {
            switch await AccountDeletion.request(code: code) {
            case .deleted:
                key = false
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

/// The invite's QR code in its own sheet: big, for a friend's camera.
struct InviteSheet: View {
    let link: URL

    var body: some View {
        SheetPage(title: L("account_invite")) { InviteCard(link: link) }
            .presentationDetents([.large])
    }
}

/// The provider's notice, coloured as it asks, with its button where the rules allow it.
private struct Notice: View {
    let p: Provider
    let payLink: Bool
    @Environment(\.openURL) private var openURL

    var body: some View {
        let (bg, fg): (Color, Color) =
            switch p.infoColor {
            case "red": (Palette.errorContainer, Palette.onErrorContainer)
            case "green": (Palette.successContainer, Palette.onSuccessContainer)
            default: (Palette.primaryContainer, Palette.onPrimaryContainer)
            }
        VStack(alignment: .leading, spacing: 8) {
            Text(p.infoText).fv(.bodySmall).foregroundStyle(fg)
            if payLink, let url = p.infoButtonURL, !p.infoButtonText.isEmpty {
                Button(p.infoButtonText) { openURL(url) }.actionStyle(prominent: false).tint(fg).fv(.label)
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(bg, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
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
        HStack(spacing: 12) {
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
            .fv(.metricSmall).foregroundStyle(a.spent ? Palette.error : Palette.onSurfaceVariant).lineLimit(1)
    }
}

private struct InviteCard: View {
    let link: URL

    var body: some View {
        VStack(spacing: 12) {
            Text(L("account_invite_title")).fv(.label).foregroundStyle(Palette.onSurface).frame(maxWidth: .infinity, alignment: .leading)
            Text(L("account_invite_text")).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant).frame(maxWidth: .infinity, alignment: .leading)
            if let qr = Self.qr(link.absoluteString) {
                // White under the code in both themes: scanners want dark modules on a light field.
                Image(uiImage: qr).interpolation(.none).resizable().scaledToFit().frame(width: 200, height: 200)
                    .padding(8).background(.white, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    .accessibilityLabel(L("account_qr_cd"))
            }
            ShareLink(item: link, message: Text(L("account_share_text", link.absoluteString))) {
                Text(L("account_share")).frame(maxWidth: .infinity)
            }
            .actionStyle(prominent: true).tint(Palette.primary).fv(.label)
        }
        .padding(16)
        .panel()
    }

    /// One pixel per module; the image view scales it up without smoothing.
    static func qr(_ text: String) -> UIImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let image = f.outputImage, let cg = CIContext().createCGImage(image, from: image.extent)
        else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// The access key — the code or subscription link the catalogue came from — once the device's owner unlocks it with
/// Face ID, Touch ID or the passcode, so it is at hand without digging through a bot or the mail.
private struct KeyCard: View {
    let key: String
    let onHide: () -> Void
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("key_title")).fv(.label).foregroundStyle(Palette.onSurface)
            Text(L("key_explain")).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
            Text(key).fv(.metric).foregroundStyle(Palette.onSurface).textSelection(.enabled)
            HStack(spacing: 8) {
                Button(copied ? L("key_copied") : L("key_copy")) {
                    // Local only and gone after a while: no Handoff to other devices.
                    UIPasteboard.general.setItems(
                        [[UIPasteboard.typeAutomatic: key]],
                        options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                    copied = true
                }
                .actionStyle(prominent: false).tint(Palette.primary)
                Button(L("key_hide"), action: onHide).tint(Palette.primary)
            }
            .fv(.label)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(Palette.outlineVariant, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
    }

    /// The device's own lock: biometrics with the passcode as the fallback. A device with no passcode has no
    /// lock to ask, so the key shows.
    static func unlock() async -> Bool {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return true }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: L("key_unlock_title"))) ?? false
    }
}
