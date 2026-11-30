import CoreImage.CIFilterBuiltins
import LocalAuthentication
import SwiftUI
import UIKit

/// The subscription on the main screen: whose it is and what is left of it at a glance, the provider's notice, and one
/// tap to reach support or see the access key (after Face ID, Touch ID or the passcode). Links to the provider show
/// only in TestFlight builds, and those that lead to a purchase (renewal, the provider's site, the invite, its payment
/// note) only where the rules allow it (`PayLink`).
struct AccountCard: View {
    let source: String
    let provider: Provider?
    let title: String
    /// The access code when the provider does not send one: the one in the link.
    var code: String?
    let onInvite: (URL) -> Void
    @State private var payLink = false
    @State private var key = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        let now = Int64(Date().timeIntervalSince1970)
        let shown = provider.map { $0.code.isEmpty ? code : $0.code } ?? code
        // A ledger of rows: the code first (support asks for it), then where to get help, the invite, and what is left.
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(heading).fv(.title).foregroundStyle(Palette.onSurface).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let p = provider { Term(expire: p.expire, now: now) }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            if let p = provider, PayLink.showsNotice(p, payLink: payLink) {
                Notice(p: p, payLink: payLink).padding(.horizontal, 14).padding(.bottom, 12)
            }
            if let shown, !shown.isEmpty {
                RowDivider()
                CodeRow(code: shown)
            }
            if let renew {
                RowDivider()
                LinkRow(symbol: "arrow.clockwise.circle", title: L("account_renew"), chevron: false) { openURL(renew) }
            }
            // Support is not a purchase: every build shows the provider's support page (support-url).
            if let s = provider?.supportURL {
                RowDivider()
                LinkRow(symbol: "bubble.left.and.text.bubble.right", title: L("account_support"), chevron: false) { openURL(s) }
            }
            if payLink, let invite = provider?.inviteURL {
                let days = provider?.inviteDays ?? 0
                RowDivider()
                LinkRow(symbol: "qrcode", title: L("account_invite"), detail: days > 0 ? L("account_invite_days", days) : nil) { onInvite(invite) }
            }
            if let p = provider {
                AccountDetails(p: p, payLink: payLink)
            } else {
                RowDivider()
                Text(L("account_no_provider")).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
                    .padding(.horizontal, 14).padding(.vertical, 12)
            }
            if !source.isEmpty && !key {
                RowDivider()
                LinkRow(symbol: "key", title: L("key_show")) { Task { key = await KeyCard.unlock() } }
            }
            if let site {
                RowDivider()
                LinkRow(symbol: "safari", title: L("account_site"), chevron: false) { openURL(site) }
            }
            if !source.isEmpty && key { KeyCard(key: source) { key = false }.padding(14) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel()
        .task { payLink = await PayLink.allowed() }
        // Hidden again whenever the app leaves the screen.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in key = false }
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

    private var site: URL? { payLink && provider?.webURL != renew ? provider?.webURL : nil }

    static let renewDays: Int64 = 14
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

/// What is left: the month's traffic (or the plan's), then the mobile reserve, each a row with its bar.
private struct AccountDetails: View {
    let p: Provider
    let payLink: Bool

    var body: some View {
        if let m = p.month {
            RowDivider()
            LeftRow(
                symbol: "chart.bar", title: L("account_left"), a: m,
                note: m.spent ? L("account_month_spent") : m.cap > 0 ? L("account_month_reset") : nil)
        } else if p.white == nil || p.total > 0 || p.used > 0 {
            RowDivider()
            LeftRow(symbol: "chart.bar", title: L("account_left"), a: Provider.Allowance(used: p.used, cap: p.total, spent: false), note: nil)
        }
        if let w = p.white {
            RowDivider()
            LeftRow(symbol: "antenna.radiowaves.left.and.right", title: L("account_white"), a: w, note: w.spent ? L("account_white_spent") : nil)
        }
        // The provider's note can be a payment pitch ("pay on our site"): it goes with the renewal button. A provider
        // that sends the code and the month's count has said in them what the note says.
        if payLink && p.month == nil && p.code.isEmpty && !p.announce.isEmpty {
            RowDivider()
            Text(p.announce).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant).padding(.horizontal, 14).padding(.vertical, 12)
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
    let symbol: String
    let title: String
    let a: Provider.Allowance
    let note: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let left = max(a.cap - a.used, 0)
        HStack(alignment: .top, spacing: 12) {
            if !typeSize.isAccessibilitySize {
                Image(systemName: symbol).symbolFont(14, .regular).foregroundStyle(Palette.onSurfaceVariant).frame(width: 22).padding(.top, 2)
            }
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
