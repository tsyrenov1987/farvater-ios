import SwiftUI

/// Sites: those reached around the tunnel, and the check of which services open through it.
struct SitesScreen: View {
    /// The tunnel carries the phone's traffic: the service check goes through it.
    let on: Bool
    let applyDirect: () -> Void
    let onRules: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ScreenHead(L("tab_sites"), caption: nil)
                SectionHead(L("direct"))
                DirectSection(apply: applyDirect).padding(16).panel()
                SectionHead(L("reach_title"))
                ReachSection(on: on).padding(16).panel()
                RowPanel { LinkRow(symbol: "dot.radiowaves.left.and.right", title: L("rules"), action: onRules) }
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}

/// Account: the subscription's card, the code and the plan, what the tunnel carried, and the app's own pages.
struct AccountScreen: View {
    let coreVersion: String
    let onCode: () -> Void
    let onSubscribe: () -> Void
    let onTraffic: () -> Void
    let onHow: () -> Void
    let onLicenses: () -> Void
    let onInvite: (URL) -> Void
    @Environment(CatalogueStore.self) private var catalogue
    @Environment(SubscriptionStore.self) private var subscription
    @Environment(\.openURL) private var openURL
    #if ORDEN_CODE
        @State private var consent = JournalConsent.shared
    #endif

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ScreenHead(L("tab_account"), caption: nil)
                if catalogue.present {
                    AccountCard(
                        source: catalogue.source ?? "", provider: Provider(json: catalogue.entries.first?.provider ?? ""),
                        title: catalogue.entries.first?.title ?? "", onInvite: onInvite)
                }
                RowPanel {
                    LinkRow(symbol: "key", title: L("code_title"), action: onCode)
                    RowDivider()
                    LinkRow(symbol: "creditcard", title: L("sub_title"), detail: subscription.subscribed ? L("sub_active") : nil, action: onSubscribe)
                    RowDivider()
                    LinkRow(symbol: "chart.bar", title: L("traffic_title"), action: onTraffic)
                }
                #if ORDEN_CODE
                    if JournalConsent.applies(catalogue.entries.map(\.source)) {
                        RowPanel {
                            LinkRow(symbol: "doc.text.magnifyingglass", title: J(consent.answer == true ? "row_on" : "row_off")) {
                                consent.asking = true
                            }
                        }
                    }
                #endif
                RowPanel {
                    LinkRow(symbol: "info.circle", title: L("how_it_works"), action: onHow)
                    RowDivider()
                    LinkRow(symbol: "doc.text", title: L("licenses"), action: onLicenses)
                    RowDivider()
                    LinkRow(symbol: "hand.raised", title: L("privacy"), chevron: false) { openURL(privacyURL) }
                }
                Text(L("version", Bundle.main.shortVersion, coreVersion.isEmpty ? CoreBridge.version : coreVersion))
                    .fv(.caption).foregroundStyle(Palette.onSurfaceVariant).padding(.horizontal, 4)
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
        }
        #if ORDEN_CODE
            .journalConsentAgain()
        #endif
    }
}
