import SwiftUI

/// The policy the store listing links to; reachable from inside the app too.
private let privacyURL = URL(string: "https://ntsautosiga.com/farvater/privacy/")!

private enum Sheet: Identifiable {
    case importing(String), how, licenses, pro

    var id: String {
        switch self {
        case .importing: return "import"
        case .how: return "how"
        case .licenses: return "licenses"
        case .pro: return "pro"
        }
    }
}

struct RootView: View {
    @Environment(TunnelController.self) private var tunnel
    @Environment(CatalogueStore.self) private var catalogue
    @Environment(ProStore.self) private var pro
    @Environment(\.openURL) private var openURL
    @State private var tab = 0
    @State private var sheet: Sheet?

    var body: some View {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        Group {
            if !catalogue.present && tunnel.state == .off {
                WelcomeScreen(onAdd: { sheet = .importing("") }, onHow: { sheet = .how })
                    .background(Palette.surface.ignoresSafeArea())
            } else {
                TabView(selection: $tab) {
                    StatusScreen(
                        state: tunnel.state, status: tunnel.status, progress: tunnel.progress, catalogue: catalogue, nowMs: nowMs,
                        onConnect: connect, onStop: tunnel.disconnect,
                        onCatalogue: { sheet = .importing(catalogue.source ?? "") },
                        onAll: { tab = 1 }
                    ) { menu }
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
        .sheet(item: $sheet) { s in
            switch s {
            case .importing(let initial):
                ImportSheet(initial: initial) { source, fetched in
                    catalogue.save(source: source, fetched: fetched)
                    // A new catalogue reaches a running tunnel by restarting it.
                    if tunnel.state.live || tunnel.state.working { connect() }
                }
            case .how: HowItWorksSheet()
            case .licenses: LicensesSheet()
            case .pro: ProSheet()
            }
        }
        // A tap of confirmation when delivery is proven, a reject when connecting fails; nothing in between.
        .sensoryFeedback(trigger: tunnel.state) { old, new in
            if new.conn == .on && old.conn != .on { return .success }
            if new.conn == .failed && old.conn != .failed { return .error }
            return nil
        }
        .onChange(of: tunnel.refreshed?.ms) {
            if let r = tunnel.refreshed { catalogue.refreshed(title: r.title, paths: r.paths, atMs: r.ms) }
        }
        #if DEBUG
            .task {
                await DebugHooks.run(catalogue: catalogue, connect: connect, killCore: tunnel.killCore)
                // -tab N and -sheet import|how|licenses|pro open a screen for screenshots.
                tab = UserDefaults.standard.integer(forKey: "tab")
                switch UserDefaults.standard.string(forKey: "sheet") {
                case "import": sheet = .importing(catalogue.source ?? "")
                case "how": sheet = .how
                case "licenses": sheet = .licenses
                case "pro": sheet = .pro
                default: break
                }
            }
        #endif
    }

    private func connect() {
        guard let source = catalogue.source else {
            sheet = .importing("")
            return
        }
        Task { await tunnel.connect(source: source, saved: catalogue.saved) }
    }

    private var menu: some View {
        Menu {
            Button { sheet = .importing(catalogue.source ?? "") } label: { Label(L("catalogue"), systemImage: "link") }
            Button { sheet = .how } label: { Label(L("how_it_works"), systemImage: "info.circle") }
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

    @ViewBuilder private var exportButton: some View {
        if pro.isPro && tunnel.state.live {
            ShareLink(item: ReceiptsExport { [tunnel] in await Self.exportData(tunnel) }, preview: SharePreview(L("export_title"))) {
                Label(L("export"), systemImage: "square.and.arrow.up").labelStyle(.iconOnly)
            }
            .tint(Palette.primary)
        } else {
            Button {
                if !pro.isPro { sheet = .pro }
            } label: {
                Label(L("export"), systemImage: "square.and.arrow.up").labelStyle(.iconOnly)
            }
            .tint(Palette.primary)
            .disabled(pro.isPro)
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

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(tunnel)
                .environment(catalogue)
                .environment(pro)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
    }
}
