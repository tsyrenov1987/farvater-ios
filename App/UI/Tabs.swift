import SwiftUI
import UIKit

/// The service check: which sites open through the tunnel.
struct ReachScreen: View {
    /// The tunnel carries the phone's traffic: the check goes through it.
    let on: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ScreenHead(L("reach_title"), caption: nil)
                ReachSection(on: on).padding(16).panel()
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}

/// The sites reached around the tunnel: on the iPhone, what Kilvater One's "Apps and VPN" is on Android.
struct DirectScreen: View {
    let apply: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ScreenHead(L("direct"), caption: nil)
                DirectSection(apply: apply).padding(16).panel()
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}

/// Everything that is not the one button, as Kilvater One's "More" on Android: connection, account and help, in three
/// labelled groups, then the version.
struct MoreScreen: View {
    let status: CoreStatus
    let live: Bool
    /// No tunnel is up or coming up: the check runs outside it, and with the VPN on would measure the VPN.
    let canCheck: Bool
    /// An access code is in: before that there is no connection to set up, and the page is the ways in and the help.
    let signedIn: Bool
    let provider: Provider?
    let coreVersion: String
    let onAccount: () -> Void
    let onCheck: () -> Void
    let onPaths: () -> Void
    let onFairway: () -> Void
    let onReach: () -> Void
    let onDirect: () -> Void
    let onRules: () -> Void
    let onTraffic: () -> Void
    let onDays: () -> Void
    let onCode: () -> Void
    let onSubscribe: () -> Void
    let onDeleted: () async -> Void
    let onHow: () -> Void
    let onLog: () -> Void
    let onLicenses: () -> Void
    @Environment(CatalogueStore.self) private var catalogue
    @Environment(\.openURL) private var openURL
    #if ORDEN_CODE
        @State private var consent = JournalConsent.shared

        /// Orden's subscription: its days without the VPN are counted.
        private var daysCounted: Bool {
            #if DEBUG
                if DayDemo.on { return true }
            #endif
            return JournalConsent.applies(catalogue.entries.map(\.source))
        }
    #endif

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                if signedIn {
                    GroupLabel(L("more_connection"))
                    RowPanel {
                        if canCheck {
                            LinkRow(symbol: "scope", title: L("check_button"), action: onCheck)
                            RowDivider()
                        }
                        LinkRow(symbol: "arrow.triangle.branch", title: L("tab_paths"), detail: live && !status.paths.isEmpty ? pathsAndRails(status) : nil, action: onPaths)
                        if live {
                            RowDivider()
                            LinkRow(symbol: "point.topleft.down.to.point.bottomright.curvepath", title: L("fairway"), action: onFairway)
                        }
                        RowDivider()
                        LinkRow(symbol: "checkmark.circle", title: L("reach_title"), action: onReach)
                        RowDivider()
                        LinkRow(symbol: "globe", title: L("direct"), action: onDirect)
                        RowDivider()
                        LinkRow(symbol: "dot.radiowaves.left.and.right", title: L("rules"), action: onRules)
                        RowDivider()
                        LinkRow(symbol: "chart.bar.xaxis", title: L("traffic_title"), action: onTraffic)
                        #if ORDEN_CODE
                            if daysCounted {
                                RowDivider()
                                LinkRow(symbol: "calendar", title: L("days_rule_head"), action: onDays)
                            }
                        #endif
                    }
                }
                GroupLabel(L("more_account"))
                AccountMore(provider: provider, onOpen: onAccount, onCode: onCode, onSubscribe: onSubscribe, onDeleted: onDeleted)
                GroupLabel(L("more_help"))
                RowPanel {
                    LinkRow(symbol: "info.circle", title: L("how_it_works"), action: onHow)
                    if signedIn {
                        RowDivider()
                        LinkRow(symbol: "receipt", title: L("tab_log"), action: onLog)
                    }
                    #if ORDEN_CODE
                        if JournalConsent.applies(catalogue.entries.map(\.source)) {
                            RowDivider()
                            LinkRow(symbol: "doc.text.magnifyingglass", title: J(consent.answer == true ? "row_on" : "row_off")) {
                                consent.asking = true
                            }
                        }
                    #endif
                    RowDivider()
                    LinkRow(symbol: "doc.text", title: L("licenses"), action: onLicenses)
                    RowDivider()
                    LinkRow(symbol: "hand.raised", title: L("privacy"), chevron: false) { openURL(privacyURL) }
                }
                Text(L("version", Bundle.main.shortVersion, coreVersion.isEmpty ? CoreBridge.version : coreVersion))
                    .fv(.caption).foregroundStyle(Palette.onSurfaceVariant).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity).padding(.top, 8)
            }
            .frame(maxWidth: 560)
            .padding(.horizontal, 20).padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        #if ORDEN_CODE
            .journalConsentAgain()
        #endif
    }
}

/// A group's small capital label above its panel.
private struct GroupLabel: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title.uppercased()).fv(.chipLabel).foregroundStyle(Palette.onSurfaceVariant)
            .accessibilityAddTraits(.isHeader)
            .padding(.leading, 4).padding(.top, 12).padding(.bottom, 2)
    }
}

/// The bar over every page opened from the one screen, as on Android: back on the left, the page's name on the right.
struct BackBar: View {
    let title: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HStack(spacing: 4) {
            Button { dismiss() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left").symbolFont(16, .semibold)
                    Text(L("back").uppercased()).fv(.chipLabel)
                }
                .foregroundStyle(Palette.primary)
                .padding(.horizontal, 8).frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer(minLength: 8)
            Text(title.uppercased()).fv(.stateLabel).foregroundStyle(Palette.onSurface).lineLimit(1)
                .padding(.trailing, 12).accessibilityAddTraits(.isHeader)
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 52)
        .barTextSize()
        .background(Palette.surface)
    }
}

extension View {
    /// A page pushed from the one screen: the system bar hidden, the back bar on top.
    func backBar(_ title: String) -> some View {
        toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) { BackBar(title: title) }
    }
}

/// With the navigation bar hidden the edge swipe back still works.
extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        viewControllers.count > 1
    }
}
