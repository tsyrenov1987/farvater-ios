import CoreImage.CIFilterBuiltins
import LocalAuthentication
import SwiftUI
import UIKit

/// The subscription: what its provider says about the account (time and traffic left, notices, support,
/// renewal, the invite), and the access key itself, shown after the device's owner unlocks it. Links to the
/// provider show only in TestFlight builds, and those that lead to a purchase only where the rules allow it (`PayLink`).
struct AccountSheet: View {
    let source: String
    let provider: Provider?
    @State private var payLink = false

    var body: some View {
        SheetPage(title: provider.map { $0.title.isEmpty ? L("account_title") : $0.title } ?? L("account_title")) {
            if let p = provider {
                AccountDetails(p: p, payLink: payLink)
                if payLink, let invite = p.inviteURL { InviteCard(link: invite) }
            } else {
                Text(L("account_no_provider")).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
            }
            if !source.isEmpty { KeyCard(key: source) }
        }
        .presentationDetents([.large])
        .task { payLink = await PayLink.allowed() }
    }
}

private struct AccountDetails: View {
    let p: Provider
    let payLink: Bool
    @Environment(\.openURL) private var openURL

    var body: some View {
        let now = Int64(Date().timeIntervalSince1970)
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
                    Button(p.infoButtonText) { openURL(url) }.buttonStyle(.bordered).tint(fg).fv(.label)
                }
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(bg, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        }
        VStack(alignment: .leading, spacing: 8) {
            line(
                L("account_until"),
                p.expire == 0
                    ? L("account_forever")
                    : p.expire <= now
                        ? L("account_ended")
                        : L(
                            "account_until_value", Date(timeIntervalSince1970: TimeInterval(p.expire)).formatted(date: .abbreviated, time: .omitted),
                            Int(Provider.daysLeft(expire: p.expire, now: now))))
            line(
                L("account_traffic"),
                p.total > 0 ? L("account_traffic_of", Fmt.bytes(p.used), Fmt.bytes(p.total)) : L("account_traffic_unlimited", Fmt.bytes(p.used)))
            if p.total > 0 { Meter(fraction: Double(p.used) / Double(p.total), color: Palette.primary) }
        }
        if !p.announce.isEmpty { Text(p.announce).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant) }
        // The notice's own button may already lead to the renewal; one button for it is enough.
        let inNotice = !p.infoText.isEmpty && !p.infoButtonText.isEmpty && p.renewURL == p.infoButtonURL
        let renew = payLink && !inNotice ? p.renewURL : nil
        let site = payLink && p.webURL != renew ? p.webURL : nil
        HStack(spacing: 8) {
            if let renew { Button(L("account_renew")) { openURL(renew) }.buttonStyle(.borderedProminent).tint(Palette.primary) }
            // Support is not a purchase: every build shows the provider's support page (support-url).
            if let s = p.supportURL { Button(L("account_support")) { openURL(s) }.buttonStyle(.bordered).tint(Palette.primary) }
            if let site { Button(L("account_site")) { openURL(site) }.tint(Palette.primary) }
        }
        .fv(.label)
    }

    private func line(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(label).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant).frame(maxWidth: .infinity, alignment: .leading)
            Text(value).fv(.bodySmall).foregroundStyle(Palette.onSurface).frame(maxWidth: .infinity, alignment: .leading)
        }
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
            .buttonStyle(.borderedProminent).tint(Palette.primary).fv(.label)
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

/// The access key — the code or subscription link the catalogue came from — hidden until the device's owner
/// unlocks it with Face ID, Touch ID or the passcode, so it is at hand without digging through a bot or the mail.
private struct KeyCard: View {
    let key: String
    @State private var shown = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("key_title")).fv(.label).foregroundStyle(Palette.onSurface)
            Text(L("key_explain")).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
            if shown {
                Text(key).fv(.metric).foregroundStyle(Palette.onSurface).textSelection(.enabled)
                HStack(spacing: 8) {
                    Button(copied ? L("key_copied") : L("key_copy")) {
                        // Local only and gone after a while: no Handoff to other devices.
                        UIPasteboard.general.setItems(
                            [[UIPasteboard.typeAutomatic: key]],
                            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                        copied = true
                    }
                    .buttonStyle(.bordered).tint(Palette.primary)
                    Button(L("key_hide")) { shown = false }.tint(Palette.primary)
                }
                .fv(.label)
            } else {
                Text(String(repeating: "•", count: 16)).fv(.metric).foregroundStyle(Palette.onSurfaceVariant)
                Button(L("key_show")) { Task { shown = await Self.unlock() } }
                    .buttonStyle(.bordered).tint(Palette.primary).fv(.label)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surfaceContainer, in: RoundedRectangle(cornerRadius: Radius.xl - 8, style: .continuous))
        // Hidden again whenever the app leaves the screen.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in shown = false }
    }

    /// The device's own lock: biometrics with the passcode as the fallback. A device with no passcode has no
    /// lock to ask, so the key shows.
    static func unlock() async -> Bool {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return true }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: L("key_unlock_title"))) ?? false
    }
}
