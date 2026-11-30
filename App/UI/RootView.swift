import SwiftUI
import WidgetKit

/// The policy the store listing links to; reachable from inside the app too.
let privacyURL = URL(string: "https://ntsautosiga.com/farvater/privacy-ios/")!

/// -reach-on has the service check ask without a tunnel, for screenshots.
private var reachForced: Bool {
    #if DEBUG
    return CommandLine.arguments.contains("-reach-on")
    #else
    return false
    #endif
}

private enum Sheet: Identifiable {
    /// `code`: the text the sign-in sheet starts with.
    case code(String), subscribe, how, licenses, rules, direct, reach, traffic
    /// The invite link whose QR code is open.
    case invite(URL)

    var id: String {
        switch self {
        case .code: return "code"
        case .subscribe: return "subscribe"
        case .how: return "how"
        case .licenses: return "licenses"
        case .rules: return "rules"
        case .direct: return "direct"
        case .reach: return "reach"
        case .traffic: return "traffic"
        case .invite: return "invite"
        }
    }
}

struct RootView: View {
    @Environment(TunnelController.self) private var tunnel
    @Environment(CatalogueStore.self) private var catalogue
    @Environment(SubscriptionStore.self) private var subscription
    @Environment(RulesStore.self) private var rules
    @Environment(DirectStore.self) private var direct
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    #if DEBUG
        // -tab 1|2 opens the journal or the paths at launch, for store screenshots on the simulator.
        @State private var tab = UserDefaults.standard.integer(forKey: "tab")
    #else
        @State private var tab = 0
    #endif
    @State private var sheet: Sheet?
    /// When the provider's details were last fetched for the subscription card.
    @State private var providerAt = Date.distantPast

    var body: some View {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        Group {
            if !catalogue.present && tunnel.state == .off {
                WelcomeScreen(onCode: { sheet = .code("") }, onSubscribe: { sheet = .subscribe }, onHow: { sheet = .how })
                    .background(Palette.surface.ignoresSafeArea())
            } else {
                TabView(selection: $tab) {
                    StatusScreen(
                        state: tunnel.state, status: tunnel.status, progress: tunnel.progress, catalogue: catalogue, nowMs: nowMs,
                        onConnect: connect, onStop: tunnel.disconnect,
                        onCatalogue: { sheet = .code(catalogue.code ?? "") },
                        onAll: { tab = 1 }
                    ) {
                        menu
                    } account: {
                        AccountCard(
                            source: catalogue.source ?? "", provider: Provider(json: catalogue.entries.first?.provider ?? ""),
                            title: catalogue.entries.first?.title ?? ""
                        ) { sheet = .invite($0) }
                    }
                    .background(Palette.surface.ignoresSafeArea())
                    .tag(0)
                    .tabItem { Label(L("tab_status"), systemImage: "chart.xyaxis.line") }

                    JournalScreen(status: tunnel.status, nowMs: nowMs) { exportButton }
                        .background(Palette.surface.ignoresSafeArea())
                        .tag(1)
                        .tabItem { Label(L("tab_log"), systemImage: "receipt") }

                    PathsScreen(status: tunnel.status, live: tunnel.state.live, catalogue: catalogue, nowMs: nowMs)
                        .background(Palette.surface.ignoresSafeArea())
                        .tag(2)
                        .tabItem { Label(L("tab_paths"), systemImage: "arrow.triangle.branch") }
                }
            }
        }
        .tint(Palette.primary)
        .journalConsent(sources: catalogue.entries.map(\.source))
        .sheet(item: $sheet) { s in
            switch s {
            case .code(let initial):
                CodeSheet(initial: initial) { source, fetched in signedIn(source, fetched) }
            case .subscribe:
                SubscribeSheet { sheet = .code("") }
            case .how: HowItWorksSheet()
            case .licenses: LicensesSheet()
            case .rules: RulesSheet { Task { await tunnel.setOnDemand(rules.rules) } }
            case .direct: DirectSheet(apply: cataloguesChanged)
            case .reach: ReachSheet(on: tunnel.state.isOn || reachForced)
            case .traffic: TrafficSheet(refresh: tunnel.noteTraffic)
            case .invite(let link): InviteSheet(link: link)
            }
        }
        // The card's details as of now: days and traffic change while the catalogue stays the same.
        .onChange(of: scenePhase, initial: true) { if scenePhase == .active { refreshProvider() } }
        // The widget, before a code is entered, leads here.
        .onOpenURL { url in
            if url.scheme == "farvater" && url.host == "account" && !catalogue.present { sheet = .code("") }
        }
        // A bought plan comes back from Orden's server as a code: the app signs in with it like with one typed in.
        .task {
            subscription.currentCode = { [catalogue] in catalogue.code }
            subscription.onCode = { code in
                let f = await CoreBridge.importCatalogue(code)
                guard f.ok, f.paths > 0 else { return false }
                signedIn(f.source, f)
                if case .subscribe = sheet { sheet = nil }
                return true
            }
        }
        .onChange(of: catalogue.present, initial: true) {
            WidgetShared.access = catalogue.present
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetShared.kind)
        }
        // A tap of confirmation when delivery is proven, a reject when connecting fails; nothing in between.
        .sensoryFeedback(trigger: tunnel.state) { old, new in
            if new.conn == .on && old.conn != .on { return .success }
            if new.conn == .failed && old.conn != .failed { return .error }
            return nil
        }
        // Controls have no timeline: the Control Center switch learns of a change made here only when told.
        .onChange(of: tunnel.state.live) {
            if #available(iOS 18.0, *) { ControlCenter.shared.reloadAllControls() }
        }
        .onChange(of: tunnel.refreshed) {
            for r in tunnel.refreshed { catalogue.refreshed(source: r.source, title: r.title, paths: r.paths, atMs: r.ms) }
        }
        #if DEBUG
            .task {
                await DebugHooks.run(catalogue: catalogue, connect: connect, killCore: tunnel.killCore, demo: tunnel.demo)
                // -tab N and -sheet code|subscribe|how|licenses|rules|direct|reach|traffic open a screen for screenshots.
                tab = UserDefaults.standard.integer(forKey: "tab")
                switch UserDefaults.standard.string(forKey: "sheet") {
                case "code": sheet = .code(catalogue.code ?? "")
                case "subscribe": sheet = .subscribe
                case "how": sheet = .how
                case "licenses": sheet = .licenses
                case "rules": sheet = .rules
                case "direct": sheet = .direct
                case "reach": sheet = .reach
                case "traffic": sheet = .traffic
                default: break
                }
            }
        #endif
    }

    private func connect() {
        guard catalogue.present else {
            sheet = .code("")
            return
        }
        Task { await tunnel.connect(catalogues: catalogue.entries, direct: direct.names, rules: rules.rules) }
    }

    /// A code entered or bought was taken: it replaces the one before, and a running tunnel restarts with it.
    private func signedIn(_ source: String, _ fetched: Fetched) {
        catalogue.save(source: source, fetched: fetched)
        providerAt = Date()
        cataloguesChanged()
    }

    /// The provider's details for the subscription card, fetched again at most every 15 minutes the app is in use.
    private func refreshProvider() {
        guard let source = catalogue.source, !source.isEmpty, Date().timeIntervalSince(providerAt) > 15 * 60 else { return }
        providerAt = Date()
        Task {
            let f = await CoreBridge.importCatalogue(source)
            if f.ok { catalogue.providerFetched(source: source, provider: f.provider) }
        }
    }

    /// A running tunnel takes changed catalogues or direct sites by restarting; a stopped one keeps them for its
    /// next start.
    private func cataloguesChanged() {
        if tunnel.state.live || tunnel.state.working {
            connect()
        } else {
            Task { await tunnel.setCatalogues(catalogue.entries, direct: direct.names) }
        }
    }

    private var menu: some View {
        Menu {
            Button { sheet = .code(catalogue.code ?? "") } label: { Label(L("code_title"), systemImage: "key") }
            Button { sheet = .subscribe } label: { Label(L("sub_title"), systemImage: "creditcard") }
            Button { sheet = .how } label: { Label(L("how_it_works"), systemImage: "info.circle") }
            Button { sheet = .rules } label: { Label(L("rules"), systemImage: "dot.radiowaves.left.and.right") }
            Button { sheet = .direct } label: { Label(L("direct"), systemImage: "arrow.uturn.right") }
            Button { sheet = .reach } label: { Label(L("reach_title"), systemImage: "checklist") }
            Button { sheet = .traffic } label: { Label(L("traffic_title"), systemImage: "chart.bar") }
            Button { sheet = .licenses } label: { Label(L("licenses"), systemImage: "doc.text") }
            Divider()
            Button(L("privacy")) { openURL(privacyURL) }
            Text(L("version", Bundle.main.shortVersion, tunnel.coreVersion.isEmpty ? CoreBridge.version : tunnel.coreVersion))
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Palette.onSurfaceVariant).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(L("menu"))
    }

    /// The journal export is free: receipts live in the running tunnel, so it works while connected.
    @ViewBuilder private var exportButton: some View {
        if tunnel.state.live {
            ShareLink(item: ReceiptsExport { [tunnel] in await Self.exportData(tunnel) }, preview: SharePreview(L("export_title"))) {
                Label(L("export"), systemImage: "square.and.arrow.up").labelStyle(.iconOnly)
            }
            .tint(Palette.primary)
        } else {
            Button {} label: {
                Label(L("export"), systemImage: "square.and.arrow.up").labelStyle(.iconOnly)
            }
            .tint(Palette.primary)
            .disabled(true)
            .accessibilityHint(L("export_needs_connection"))
        }
    }

    /// The export file: versions, the moment, and every receipt the running core holds.
    private static func exportData(_ tunnel: TunnelController) async -> Data {
        let receipts = await tunnel.receipts()
        let o: [String: Any] = [
            "app": Bundle.main.shortVersion, "core": tunnel.coreVersion,
            "exported_at": ISO8601DateFormatter().string(from: Date()), "receipts": receipts,
        ]
        return (try? JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    }
}

extension Bundle {
    var shortVersion: String { infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }
}

@main
struct FarvaterApp: App {
    @State private var tunnel = TunnelController()
    @State private var catalogue = CatalogueStore()
    @State private var subscription = SubscriptionStore()
    @State private var rules = RulesStore()
    @State private var direct = DirectStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(tunnel)
                .environment(catalogue)
                .environment(subscription)
                .environment(rules)
                .environment(direct)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
    }
}
