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

/// -sampleaccount YES puts a made-up account under the compass (code DEMO-0000), for screenshots of its rows;
/// with -sampleended YES its term is over.
private var sampleAccount: Provider? {
    #if DEBUG
    guard UserDefaults.standard.bool(forKey: "sampleaccount") else { return nil }
    let gb: Int64 = 1 << 30
    let d = UserDefaults.standard
    // -sampledays N: the days left; -sampleused N: gigabytes of the month's 300; -samplefree YES: no end and no cap.
    let left = d.bool(forKey: "sampleended") ? -2 : d.object(forKey: "sampledays") == nil ? 23 : d.integer(forKey: "sampledays")
    let used = Int64(d.object(forKey: "sampleused") == nil ? 38 : d.integer(forKey: "sampleused"))
    let free = d.bool(forKey: "samplefree")
    return Provider(json: """
        {"title":"Demo","expire":\(free ? 0 : Int64(Date().timeIntervalSince1970) + Int64(left) * 86_400),"support_url":"https://example.com",
        "code":"DEMO-0000",
        "month":{"used":\(used * gb),"cap":\(free ? 0 : 300 * gb),"spent":\(!free && used >= 300)},"white":{"used":\(3 * gb),"cap":\(10 * gb),"spent":false}}
        """)
    #else
    return nil
    #endif
}

/// -tabs YES shows the main screen without a code, for screenshots of its layout on the simulator.
private var tabsForced: Bool {
    #if DEBUG
    return UserDefaults.standard.bool(forKey: "tabs")
    #else
    return false
    #endif
}

#if DEBUG
/// -rosedemo YES: a made-up switchboard on the compass, for the simulator. Every two seconds the shares drift, every
/// eight the lead passes on, one path in turn sits on the bench, and the leader and two others carry bytes.
/// The log and the paths show it as it was when they were opened.
private enum RoseDemo {
    static var on: Bool { UserDefaults.standard.bool(forKey: "rosedemo") }

    static func status(_ date: Date) -> CoreStatus {
        let step = Int(date.timeIntervalSinceReferenceDate / 2)
        let rails = ["kilvater", "xhttp", "reality", "hy2", "ws", "cdn"]
        let n = 14
        let lead = (step / 4) % 4
        let bench = 6 + (step / 3) % 6
        var paths: [PathState] = []
        for i in 0..<n {
            var p = PathState()
            p.id = "demo-\(i)"
            p.rail = rails[i % rails.count]
            p.leader = i == lead
            p.receipts = i < 11 ? 5 + i : 0
            p.delivMean = p.receipts > 0 ? 0.3 + 0.6 * abs(sin(Double(step + i * 3) * 0.7)) + (p.leader ? 0.4 : 0) : 0
            p.tripped = i == bench ? "reset" : ""
            let carrying = p.leader || i == (lead + 1) % 4 || i == 5
            p.downBytes = carrying ? Int64(step) * 40_000 : 1_000
            paths.append(p)
        }
        var s = CoreStatus()
        s.leader = "demo-\(lead)"
        s.paths = paths
        s.flows = 6
        let now = Int64(date.timeIntervalSince1970 * 1000)
        s.recent = [("mail.example.com", 41_800, 74, 212, 3), ("news.example.org", 186_400, 88, 460, 0), ("photos.example.net", 1_240_000, 69, 1_380, 0)]
            .enumerated().map { i, r in
                Receipt(
                    atMs: now - Int64(9 - i * 3) * 1000, path: "demo-\(r.4)", end: "done", wireMs: r.2 / 2, firstByteMs: r.2, up: 2_100, down: r.1,
                    durMs: r.3, dst: r.0)
            }
        return s
    }
}
#endif

/// `check` and `checked`: the check of the network and all its routes.
private enum Pushed: Hashable { case more, account, details, log, paths, reach, direct, days, check, checked }

private enum Sheet: Identifiable {
    /// `code`: the text the sign-in sheet starts with; `auto`: check it at once (a one-tap link from the bot or the site).
    case code(String, auto: Bool = false), subscribe, how, licenses, rules, traffic

    var id: String {
        switch self {
        case .code: return "code"
        case .subscribe: return "subscribe"
        case .how: return "how"
        case .licenses: return "licenses"
        case .rules: return "rules"
        case .traffic: return "traffic"
        }
    }
}

struct RootView: View {
    @Environment(TunnelController.self) private var tunnel
    @Environment(CatalogueStore.self) private var catalogue
    @Environment(SubscriptionStore.self) private var subscription
    @Environment(RulesStore.self) private var rules
    @Environment(DirectStore.self) private var direct
    @Environment(RouteCheck.self) private var check
    @Environment(Addresses.self) private var addresses
    @Environment(\.scenePhase) private var scenePhase
    @State private var sheet: Sheet?
    /// "More" and the pages under it, or the paths from the rose, opened from the one screen.
    @State private var pushed: [Pushed] = []
    /// The live chart: fed while the tunnel is up, opened full screen from "More".
    @State private var fairway = Fairway()
    @State private var fairwayOpen = false
    /// When the provider's details were last fetched for the subscription card.
    @State private var providerAt = Date.distantPast
    /// A code opened by a purchase reaches the servers with their next sync: until then a connection may fail, and the
    /// screen says why.
    @State private var codeFresh = false
    /// The link in use, when it was paid on and its catalogue didn't load: the card still shows the old end.
    /// Kept, as the app may be closed before it does.
    @AppStorage("unread") private var unread: String?
    @AppStorage("unreadSince") private var unreadSince = 0.0
    #if ORDEN_CODE
        /// What Orden said about the days the VPN was silent, and the last one given back that was seen in the calendar.
        @State private var credit = DayCredit(json: WidgetShared.credit)
        @AppStorage("daysSeen") private var daysSeen = ""
    #endif

    var body: some View {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        NavigationStack(path: $pushed) {
            Group {
                if !catalogue.present && tunnel.state == .off && !tabsForced {
                    // Before a code or a purchase: whether the routes get through on this network.
                    CheckScreen(
                        onMore: { pushed = [.more] }, onCode: { sheet = .code("") }, onSubscribe: { sheet = .subscribe },
                        onRoutes: { pushed = [.checked] }
                    )
                    .background(Palette.surface.ignoresSafeArea())
                } else {
                    home(nowMs: nowMs)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Pushed.self) { p in
                Group {
                    switch p {
                    case .more:
                        more.backBar(L("more"))
                    case .account:
                        AccountScreen(
                            provider: provider, refresh: { await refreshProvider(after: 60) }, onTraffic: { sheet = .traffic },
                            onSubscribe: { sheet = .subscribe }
                        )
                        .backBar(L("account_title"))
                    case .details:
                        let now = shownState(nowMs: nowMs)
                        DetailsScreen(state: now, status: shown.status, own: shownOwn, seen: shownSeen) { pushed.append(.log) }
                            .backBar(L("details_title"))
                    case .log:
                        JournalScreen(status: shown.status, nowMs: nowMs) { exportButton }.backBar(L("tab_log"))
                    case .paths:
                        PathsScreen(status: shown.status, live: shown.live, catalogue: catalogue, nowMs: nowMs)
                            .backBar(L("tab_paths"))
                    case .reach:
                        ReachScreen(on: tunnel.state.isOn || reachForced).backBar(L("reach_title"))
                    case .direct:
                        DirectScreen(apply: cataloguesChanged).backBar(L("direct"))
                    case .days:
                        #if ORDEN_CODE
                            DaysScreen(credit: credit, note: tunnel.noteTraffic) { await syncDays(anyway: true) }.backBar(L("days_title"))
                                .onChange(of: credit, initial: true) { daysSeen = max(daysSeen, credit.lastGiven) }
                        #endif
                    case .check:
                        CheckScreen(
                            saved: catalogue.entries.first?.saved, onCode: { sheet = .code("") }, onSubscribe: { sheet = .subscribe },
                            onConnect: { pushed = []; connect() }, onRoutes: { pushed.append(.checked) }
                        )
                        .backBar(L("check_button"))
                    case .checked:
                        CheckRoutesScreen().backBar(L("check_routes"))
                    }
                }
                .background(Palette.surface.ignoresSafeArea())
            }
        }
        .tint(Palette.primary)
        .journalConsent(sources: catalogue.entries.map(\.source))
        .sheet(item: $sheet) { s in
            switch s {
            case .code(let initial, let auto):
                CodeSheet(initial: initial, autoCheck: auto, onSubscribe: { sheet = .subscribe }) { source, fetched in signedIn(source, fetched) }
            case .subscribe:
                SubscribeSheet { sheet = .code(subscription.lastCode ?? "") }
            case .how: HowItWorksSheet()
            case .licenses: LicensesSheet()
            case .rules: RulesSheet { Task { await tunnel.setOnDemand(rules.rules) } }
            case .traffic: TrafficSheet(refresh: tunnel.noteTraffic)
            }
        }
        .onChange(of: tunnel.status, initial: true) { if tunnel.state.live { fairway.feed(tunnel.status) } }
        .onChange(of: tunnel.state.live) {
            if !tunnel.state.live { fairwayOpen = false }
            #if DEBUG
                // -fairway YES opens the live chart full screen once the tunnel is up, for recordings on the simulator.
                if tunnel.state.live, UserDefaults.standard.bool(forKey: "fairway") { fairwayOpen = true }
            #endif
        }
        .fullScreenCover(isPresented: $fairwayOpen) {
            FairwayScreen(fairway: fairway, sea: tunnel.state.isOn ? .on : .proving, onClose: { fairwayOpen = false })
        }
        // The card's details as of now: days and traffic change while the catalogue stays the same.
        .onChange(of: scenePhase, initial: true) {
            guard scenePhase == .active else { return }
            Task { await refreshProvider(after: 15 * 60) }
            #if ORDEN_CODE
                Task { await syncDays() }
            #endif
        }
        // The address sites see, asked anew when the tunnel comes up or goes down and when the app is opened.
        .task(id: [String(catalogue.present), String(scenePhase == .active), String(tunnel.state.isOn), String(tunnel.down), tunnel.status.leader, addresses.network]) {
            guard catalogue.present, scenePhase == .active else { return }
            await addresses.refresh(on: tunnel.state.isOn, off: tunnel.down && !tunnel.state.isOn)
        }
        .task { await addresses.watch() }
        // Auto-connect or iOS's own switch brought the tunnel up during a check: from here on it would measure the VPN.
        .onChange(of: tunnel.down) {
            guard !tunnel.down else { return }
            check.stop()
            pushed.removeAll { $0 == .check || $0 == .checked }
        }
        .task(id: codeFresh) {
            guard codeFresh else { return }
            try? await Task.sleep(for: .seconds(300))
            if !Task.isCancelled { codeFresh = false }
        }
        .task(id: [unread ?? "", String(scenePhase == .active), String(tunnel.state.isOn), addresses.network]) {
            var wait = 10
            while scenePhase == .active, let source = unread {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled else { return }
                await fetchProvider(source)
                wait = min(wait * 2, 600)
            }
        }
        // The widget, before a code is entered, leads here.
        .onOpenURL { url in
            if url.scheme == "farvater" && url.host == "account" && !catalogue.present { sheet = .code("") }
            // Orden's one-tap link (myorden.ru/fv?c=… on an iPhone, 01.12.2026): the code arrives filled in. With no
            // catalogue yet it is checked and taken at once; over an existing one only by the person's tap.
            if url.scheme == "farvater" && url.host == "import", let code = Self.linkedCode(url) {
                sheet = .code(code, auto: !catalogue.present)
            }
        }
        // A bought plan comes back from Orden's server as a code: the app signs in with it like with one typed in.
        .task {
            subscription.currentCode = { [catalogue] in catalogue.code }
            subscription.currentLink = { [catalogue] in catalogue.source }
            subscription.onCode = { code, fresh, asked, before in
                guard
                    let f = await SubscriptionStore.accepted(
                        code, asked: asked, before: before, current: { catalogue.source },
                        fetch: { await CoreBridge.importCatalogue($0) })
                else {
                    guard code == catalogue.code else { return false }
                    // Paid on for the code in use, only its catalogue didn't load: it is asked for until it does.
                    if fresh { codeFresh = true }
                    unread = catalogue.source
                    unreadSince = Date().timeIntervalSince1970
                    if asked, case .subscribe = sheet { sheet = nil }
                    return true
                }
                if fresh { codeFresh = true }
                // Paid on for the code in use: calls and downloads through its tunnel go on.
                signedIn(f.source, f, restart: f.source != catalogue.source)
                if case .subscribe = sheet { sheet = nil }
                return true
            }
            subscription.listen()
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
            for r in tunnel.refreshed { catalogue.refreshed(source: r.source, title: r.title, paths: r.paths, atMs: r.ms, provider: r.provider) }
        }
        #if DEBUG
            .task {
                await DebugHooks.run(catalogue: catalogue, connect: connect, killCore: tunnel.killCore, demo: tunnel.demo)
                // -push details|more|log|paths|reach|sites|days|check and -sheet code|subscribe|how|licenses|rules|traffic open a screen for screenshots.
                switch UserDefaults.standard.string(forKey: "push") {
                case "details": pushed = [.details]
                case "more": pushed = [.more]
                case "account": pushed = [.account]
                case "log": pushed = [.more, .log]
                case "paths": pushed = [.paths]
                case "reach": pushed = [.more, .reach]
                case "sites": pushed = [.more, .direct]
                case "days": pushed = [.more, .days]
                case "check": pushed = [.more, .check]
                default: break
                }
                switch UserDefaults.standard.string(forKey: "sheet") {
                case "code": sheet = .code(catalogue.code ?? DebugHooks.codeAnswer.map { _ in "DEMO-0000" } ?? "", auto: DebugHooks.codeAnswer != nil)
                case "subscribe": sheet = .subscribe
                case "how": sheet = .how
                case "licenses": sheet = .licenses
                case "rules": sheet = .rules
                case "traffic": sheet = .traffic
                default: break
                }
            }
        #endif
    }

    /// What the log and the paths show.
    private var shown: (status: CoreStatus, live: Bool) {
        #if DEBUG
            if RoseDemo.on { return (RoseDemo.status(Date()), true) }
        #endif
        return (tunnel.status, tunnel.state.live)
    }

    /// What the home screen and its details show.
    private func shownState(nowMs: Int64) -> TunnelState {
        #if DEBUG
            if RoseDemo.on {
                return .on(
                    proof: Proof(ok: true, bytes: 262_144, ms: 412, firstByteMs: 96, path: "demo-0", rail: "kilvater"), sinceMs: nowMs,
                    fromSaved: false)
            }
            // -samplestate loading|proving|failed|silent: a state the simulator can't reach without a VPN, for screenshots.
            switch UserDefaults.standard.string(forKey: "samplestate") {
            case "loading": return .loading
            case "proving": return .proving(attempt: 2, error: "")
            case "failed": return .failed(.tunnel, detail: "")
            case "silent": return .silent
            default: break
            }
        #endif
        return tunnel.state
    }

    @ViewBuilder private func home(nowMs: Int64) -> some View {
        #if DEBUG
            if RoseDemo.on {
                TimelineView(.periodic(from: .now, by: 2)) { t in
                    homeScreen(state: shownState(nowMs: nowMs), status: RoseDemo.status(t.date), nowMs: nowMs)
                }
            } else {
                homeScreen(state: shownState(nowMs: nowMs), status: tunnel.status, nowMs: nowMs)
            }
        #else
            homeScreen(state: tunnel.state, status: tunnel.status, nowMs: nowMs)
        #endif
    }

    private func note(_ key: String) -> some View {
        Text(L(key)).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
            .multilineTextAlignment(.center).frame(maxWidth: .infinity).fixedSize(horizontal: false, vertical: true)
    }

    private func homeScreen(state: TunnelState, status: CoreStatus, nowMs: Int64) -> some View {
        HomeScreen(
            state: state, status: status, progress: tunnel.progress, country: shownSeen?.country, nowMs: nowMs,
            onConnect: connect, onStop: tunnel.disconnect,
            onPaths: { pushed = [.paths] }, onMore: { pushed = [.more] }
        ) {
            if case .on = state {
                RowPanel { LinkRow(symbol: "list.bullet.rectangle", title: L("details_more")) { pushed = [.details] } }
            } else if codeFresh {
                note("code_fresh")
            }
            if unread != nil { note("sub_unread") }
            #if ORDEN_CODE
                let news = DayCalendar.news(credit, seen: daysSeen)
                if !news.isEmpty { DaysNews(days: news) { pushed = [.more, .days] } }
            #endif
            if let sample = sampleAccount {
                AccountCard(provider: sample, title: "Demo", onOpen: { pushed = [.account] }, onSubscribe: { sheet = .subscribe })
            } else if catalogue.present {
                AccountCard(
                    provider: provider, title: catalogue.entries.first?.title ?? "", onOpen: { pushed = [.account] },
                    onSubscribe: { sheet = .subscribe })
            } else {
                RowPanel { LinkRow(symbol: "key", title: L("code_title")) { sheet = .code("") } }
            }
        }
        .background(Palette.surface.ignoresSafeArea())
    }

    /// The two addresses of the screen; made up, out of the ranges kept for examples, with the made-up account.
    private var shownOwn: Addresses.Seen? { sampleAccount == nil ? addresses.own : .init(ip: "203.0.113.24", country: "US") }
    private var shownSeen: Addresses.Seen? { sampleAccount == nil ? addresses.seen : .init(ip: "198.51.100.7", country: "NL") }

    /// What the subscription's provider said about the account, as the catalogue last brought it.
    private var provider: Provider? {
        guard sampleAccount == nil, let e = catalogue.entries.first else { return sampleAccount }
        let said = e.providerMs > 0 ? e.providerMs : e.updatedMs
        return Provider(json: e.provider)?.at(Int64(Date().timeIntervalSince1970), asOf: said / 1000)
    }

    /// The "More" page: the paths and the pages under it are pushed over it and come back to it.
    private var more: some View {
        MoreScreen(
            status: tunnel.status, live: tunnel.state.live, canCheck: tunnel.down && !tunnel.state.working && !tunnel.state.live, signedIn: catalogue.present || tunnel.state != .off || sampleAccount != nil,
            provider: provider, coreVersion: tunnel.coreVersion,
            onAccount: { pushed.append(.account) }, onCheck: { pushed.append(.check) },
            onPaths: { pushed.append(.paths) }, onFairway: { fairwayOpen = true },
            onReach: { pushed.append(.reach) }, onDirect: { pushed.append(.direct) },
            onRules: { sheet = .rules }, onTraffic: { sheet = .traffic }, onDays: { pushed.append(.days) },
            onCode: { sheet = .code(catalogue.code ?? "") }, onSubscribe: { sheet = .subscribe },
            onDeleted: { await accountDeleted() },
            onHow: { sheet = .how }, onLog: { pushed.append(.log) }, onLicenses: { sheet = .licenses })
    }

    /// The code inside `farvater://import?c=ORDEN-…`; nil when the link carries none.
    static func linkedCode(_ url: URL) -> String? {
        let c = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "c" }?.value
        let code = c?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return code.isEmpty || code.count > 200 ? nil : code
    }

    private func connect() {
        guard catalogue.present else {
            sheet = .code("")
            return
        }
        Task { await tunnel.connect(catalogues: catalogue.entries, direct: direct.names, rules: rules.rules) }
    }

    /// The account was deleted on Orden's server: the tunnel and its configuration go, the code is forgotten, and the
    /// app is back at its first screen.
    private func accountDeleted() async {
        // What was saved goes first: stopping the tunnel takes seconds, and the app may be closed meanwhile.
        subscription.accountDeleted()
        catalogue.clear()
        check.forget()
        #if ORDEN_CODE
            WidgetShared.credit = nil
            credit = DayCredit()
        #endif
        codeFresh = false
        unread = nil
        pushed = []
        sheet = nil
        await tunnel.forget()
    }

    /// A code entered or bought was taken: it replaces the one before, and a running tunnel restarts with it. Without
    /// `restart` one that carries traffic is left alone: it fetches the changes of its catalogue by itself.
    private func signedIn(_ source: String, _ fetched: Fetched, restart: Bool = true) {
        if !catalogue.present {
            // The first screen's pages and its check of the guest's routes are over.
            pushed = []
            check.forget()
        }
        catalogue.save(source: source, fetched: fetched)
        subscription.signedIn()
        providerAt = Date()
        unread = nil
        if restart || !tunnel.state.isOn { cataloguesChanged() }
        #if ORDEN_CODE
            Task { await syncDays() }
        #endif
    }

    #if ORDEN_CODE
        /// Sends the days the server has not judged yet and takes its word; one given back made the term longer.
        private func syncDays(anyway: Bool = false) async {
            #if DEBUG
                if DayDemo.on { return credit = DayDemo.credit }
            #endif
            guard let source = catalogue.source else { return }
            await DayCredit.sync(catalogue.entries.map(\.source), anyway: anyway)
            let now = DayCredit(json: WidgetShared.credit)
            let more = now.lastGiven > credit.lastGiven
            credit = now
            if more { await fetchProvider(source) }
        }
    #endif

    /// The provider's details for the subscription card, fetched again at most every 15 minutes the app is in use.
    private func refreshProvider(after seconds: TimeInterval) async {
        guard let source = catalogue.source, !source.isEmpty, Date().timeIntervalSince(providerAt) > seconds else { return }
        let before = providerAt
        providerAt = Date()
        // A fetch that failed does not count: the next opening of the app asks again, not in 15 minutes.
        if await !fetchProvider(source) { providerAt = before }
    }

    @discardableResult
    private func fetchProvider(_ source: String) async -> Bool {
        let f = await CoreBridge.importCatalogue(source)
        if f.ok { catalogue.providerFetched(source: source, provider: f.provider) }
        let justPaid = Date().timeIntervalSince1970 - unreadSince < 300
        if unread == source, SubscriptionStore.settled(source, f, justPaid: justPaid) { unread = nil }
        return f.ok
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
    @State private var check = RouteCheck()
    @State private var addresses = Addresses()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(tunnel)
                .environment(catalogue)
                .environment(subscription)
                .environment(rules)
                .environment(direct)
                .environment(check)
                .environment(addresses)
        }
    }
}
