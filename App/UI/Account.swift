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
    let onInvite: (URL) -> Void
    @State private var payLink = false
    @State private var key = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        let now = Int64(Date().timeIntervalSince1970)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(heading).fv(.title).foregroundStyle(Palette.onSurface).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let p = provider { Term(expire: p.expire, now: now) }
            }
            if let p = provider {
                AccountDetails(p: p, payLink: payLink)
            } else {
                Text(L("account_no_provider")).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
            }
            Flow(spacing: 8) {
                if let renew { Button(L("account_renew")) { openURL(renew) }.actionStyle(prominent: true).tint(Palette.primary) }
                // Support is not a purchase: every build shows the provider's support page (support-url).
                if let s = provider?.supportURL { Button(L("account_support")) { openURL(s) }.actionStyle(prominent: false).tint(Palette.primary) }
                if payLink, let invite = provider?.inviteURL {
                    let days = provider?.inviteDays ?? 0
                    Button { onInvite(invite) } label: {
                        Label(days > 0 ? L("account_invite_bonus", days) : L("account_invite"), systemImage: "qrcode")
                    }
                    .actionStyle(prominent: false).tint(Palette.primary)
                }
                // The rarely needed ones wait behind "More".
                if (!source.isEmpty && !key) || site != nil {
                    Menu(L("account_more")) {
                        if !source.isEmpty && !key { Button(L("key_show")) { Task { key = await KeyCard.unlock() } } }
                        if let site { Button(L("account_site")) { openURL(site) } }
                    }
                    .tint(Palette.primary)
                }
            }
            .fv(.label)
            if !source.isEmpty && key { KeyCard(key: source) { key = false } }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surfaceContainer, in: RoundedRectangle(cornerRadius: Radius.xl - 8, style: .continuous))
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
        Text(text).fv(.label).lineLimit(1).fixedSize()
            .foregroundStyle(urgent ? Palette.onErrorContainer : Palette.onSecondaryContainer)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(urgent ? Palette.errorContainer : Palette.secondaryContainer, in: Capsule())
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

private struct AccountDetails: View {
    let p: Provider
    let payLink: Bool
    @Environment(\.openURL) private var openURL

    var body: some View {
        if PayLink.showsNotice(p, payLink: payLink) {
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
        if !p.code.isEmpty { CodeRow(code: p.code) }
        if p.month != nil || p.white != nil {
            if let m = p.month {
                AllowanceRow(
                    title: L("account_month"), a: m, note: m.spent ? L("account_month_spent") : m.cap > 0 ? L("account_month_reset") : nil)
            }
            if let w = p.white { AllowanceRow(title: L("account_white"), a: w, note: w.spent ? L("account_white_spent") : nil) }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                let traffic = p.total > 0 ? L("account_traffic_of", Fmt.bytes(p.used), Fmt.bytes(p.total)) : L("account_traffic_unlimited", Fmt.bytes(p.used))
                Text(L("account_traffic_line", traffic)).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
                if p.total > 0 {
                    let f = min(max(Double(p.used) / Double(p.total), 0), 1)
                    Meter(fraction: f, color: f >= 0.9 ? Palette.error : Palette.primary)
                }
            }
        }
        // The provider's note can be a payment pitch ("pay on our site"): it goes with the renewal button. A provider
        // that sends the code and the month's count has said in them what the note says.
        if payLink && p.month == nil && p.code.isEmpty && !p.announce.isEmpty {
            Text(p.announce).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
        }
    }
}

/// The account's code, copied with one tap: what support asks for first.
private struct CodeRow: View {
    let code: String
    @State private var copied = false

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("account_code")).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
                Text(code).fv(.metric).foregroundStyle(Palette.onSurface).lineLimit(1).minimumScaleFactor(0.7).textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(copied ? L("account_code_copied") : L("key_copy")) {
                // Local only and gone after a while: no Handoff to other devices.
                UIPasteboard.general.setItems(
                    [[UIPasteboard.typeAutomatic: code]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                copied = true
            }
            .tint(Palette.primary).fv(.label)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Palette.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
    }
}

/// Used of a cap with its bar; with no cap, just what was used.
private struct AllowanceRow: View {
    let title: String
    let a: Provider.Allowance
    let note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).fv(.bodySmall).foregroundStyle(Palette.onSurface)
                Spacer(minLength: 8)
                Text(a.cap > 0 ? L("account_traffic_of", Fmt.bytes(a.used), Fmt.bytes(a.cap)) : Fmt.bytes(a.used))
                    .fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
            }
            if a.cap > 0 {
                let f = min(max(Double(a.used) / Double(a.cap), 0), 1)
                Meter(fraction: a.spent ? 1 : f, color: a.spent || f >= 0.9 ? Palette.error : Palette.primary)
            }
            if let note { Text(note).fv(.bodySmall).foregroundStyle(a.spent ? Palette.error : Palette.onSurfaceVariant) }
        }
    }
}

/// Buttons in rows: as many as fit, then the next row.
private struct Flow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(subviews, width: proposal.width ?? .infinity)
        let width = rows.map { r in r.reduce(0) { $0 + $1.width } + spacing * CGFloat(max(r.count - 1, 0)) }.max() ?? 0
        let height = rows.map { $0.map(\.height).max() ?? 0 }.reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var i = 0
        var y = bounds.minY
        for row in rows(subviews, width: bounds.width) {
            var x = bounds.minX
            let h = row.map(\.height).max() ?? 0
            for size in row {
                subviews[i].place(at: CGPoint(x: x, y: y + (h - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
                i += 1
            }
            y += h + spacing
        }
    }

    private func rows(_ subviews: Subviews, width: CGFloat) -> [[CGSize]] {
        var rows: [[CGSize]] = [[]]
        var x: CGFloat = 0
        for v in subviews {
            let size = v.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                rows.append([])
                x = 0
            }
            rows[rows.count - 1].append(size)
            x += size.width + spacing
        }
        return rows.filter { !$0.isEmpty }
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
        .background(Palette.surfaceContainer, in: RoundedRectangle(cornerRadius: Radius.xl - 8, style: .continuous))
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
        .background(Palette.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
    }

    /// The device's own lock: biometrics with the passcode as the fallback. A device with no passcode has no
    /// lock to ask, so the key shows.
    static func unlock() async -> Bool {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return true }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: L("key_unlock_title"))) ?? false
    }
}
