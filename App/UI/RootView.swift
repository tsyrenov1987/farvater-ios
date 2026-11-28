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
    /// `importing`: the catalogue to replace (nil: a new one) and the text the sheet starts with.
    case importing(Int?, String), catalogues, how, licenses, pro, rules, direct, reach, traffic
    /// The invite link whose QR code is open.
    case invite(URL)

    var id: String {
        switch self {
        case .importing: return "import"
        case .catalogues: return "catalogues"
        case .how: return "how"
        case .licenses: return "licenses"
        case .pro: return "pro"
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
    @Environment(ProStore.self) private var pro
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
                WelcomeScreen(onAdd: { sheet = .importing(nil, "") }, onHow: { sheet = .how })
                    .background(Palette.surface.ignoresSafeArea())
            } else {
                TabView(selection: $tab) {
                    StatusScreen(
                        state: tunnel.state, status: tunnel.status, progress: tunnel.progress, catalogue: catalogue, nowMs: nowMs,
                        onConnect: connect, onStop: tunnel.disconnect,
                        onCatalogue: { sheet = .catalogues },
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
            case .importing(let index, let initial):
                ImportSheet(initial: initial) { source, fetched in
                    catalogue.save(index, source: source, fetched: fetched)
                    cataloguesChanged()
                }
            case .catalogues:
                CataloguesSheet(
                    onEdit: { sheet = .importing($0, catalogue.entries[$0].source) },
                    onAdd: { sheet = pro.isPro ? .importing(nil, "") : .pro },
                    onRemove: {
                        catalogue.remove(at: $0)
                        cataloguesChanged()
                    })
            case .how: HowItWorksSheet()
            case .licenses: LicensesSheet()
            case .pro: ProSheet()
            case .rules: RulesSheet { Task { await tunnel.setOnDemand(pro.isPro ? rules.rules : []) } }
            case .direct: DirectSheet(apply: cataloguesChanged)
            case .reach: ReachSheet(on: tunnel.state.isOn || reachForced)
            case .traffic: TrafficSheet(refresh: tunnel.noteTraffic)
            case .invite(let link): InviteSheet(link: link)
            }
        }
        // The card's details as of now: days and traffic change while the catalogue stays the same.
        .onChange(of: scenePhase, initial: true) { if scenePhase == .active { refreshProvider() } }
        // The widget, without Pro, leads here.
        .onOpenURL { url in
            if url.scheme == "farvater" && url.host == "pro" { sheet = .pro }
        }
        // Without Pro (never bought, or refunded) iOS stops following the auto-connect rules, and the tunnel
        // takes the main catalogue only.
        .onChange(of: pro.lapsed, initial: true) { _, lapsed in
            guard lapsed else { return }
            Task {
                await tunnel.setOnDemand([])
                await tunnel.setCatalogues(catalogue.inUse(pro: false), direct: direct.names)
            }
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
                // -tab N and -sheet import|catalogues|how|licenses|pro|rules|direct|reach|traffic open a screen for screenshots.
                tab = UserDefaults.standard.integer(forKey: "tab")
                switch UserDefaults.standard.string(forKey: "sheet") {
                case "import": sheet = .importing(0, catalogue.source ?? "")
                case "catalogues": sheet = .catalogues
                case "how": sheet = .how
                case "licenses": sheet = .licenses
                case "pro": sheet = .pro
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
            sheet = .importing(nil, "")
            return
        }
        Task {
            await pro.ready()
            await tunnel.connect(catalogues: catalogue.inUse(pro: pro.isPro), direct: direct.names, rules: pro.isPro ? rules.rules : [])
        }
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
            Task { await tunnel.setCatalogues(catalogue.inUse(pro: pro.isPro), direct: direct.names) }
        }
    }

    private var menu: some View {
        Menu {
            Button { sheet = .catalogues } label: { Label(L("catalogues"), systemImage: "link") }
            Button { sheet = .how } label: { Label(L("how_it_works"), systemImage: "info.circle") }
            Button { sheet = pro.isPro ? .rules : .pro } label: { Label(L("rules"), systemImage: "dot.radiowaves.left.and.right") }
            Button { sheet = .direct } label: { Label(L("direct"), systemImage: "arrow.uturn.right") }
            Button { sheet = .reach } label: { Label(L("reach_title"), systemImage: "checklist") }
            Button { sheet = .traffic } label: { Label(L("traffic_title"), systemImage: "chart.bar") }
            Button { sheet = .pro } label: { Label(L("pro"), systemImage: "sparkles") }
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
    @State private var pro = ProStore()
    @State private var rules = RulesStore()
    @State private var direct = DirectStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(tunnel)
                .environment(catalogue)
                .environment(pro)
                .environment(rules)
                .environment(direct)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
    }
}
