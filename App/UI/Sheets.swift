import NetworkExtension
import StoreKit
import SwiftUI
import UniformTypeIdentifiers

/// Sign in with Orden's access code, typed or pasted, alone or inside the message it came in. The code is checked with
/// Orden's server and taken at once when it works. What Orden learns is said here, before the code is sent (5.4).
struct CodeSheet: View {
    let initial: String
    var autoCheck = false
    let onSubscribe: () -> Void
    let onSave: (String, Fetched) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @State private var checking = false
    @State private var result: Fetched?
    @FocusState private var focused: Bool

    private var source: String { input.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(L("code_title")).fv(.title).foregroundStyle(Palette.onSurface)
                    Text(L("code_hint")).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
                    HStack(spacing: 8) {
                        TextField("ORDEN-XXXXX-XXXXX", text: $input)
                            .accessibilityLabel(L("code_title"))
                            .fv(.metric).foregroundStyle(Palette.onSurface)
                            .textInputAutocapitalization(.characters).autocorrectionDisabled()
                            .submitLabel(.go).onSubmit { Task { await check() } }
                            .focused($focused)
                            .onChange(of: input) { result = nil }
                        PasteButton(payloadType: String.self) { strings in
                            guard let text = strings.first?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return }
                            input = text
                            Task { await check() }
                        }
                        .buttonBorderShape(.capsule).labelStyle(.iconOnly).tint(Palette.secondaryContainer)
                        .accessibilityLabel(L("paste"))
                    }
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .background(Palette.surfaceContainerLowest, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                            .strokeBorder(focused ? Palette.primary : Palette.outline, lineWidth: focused ? 2 : 1)
                    )

                    VStack(alignment: .leading, spacing: 16) {
                        Group {
                            if checking {
                                Text(L("code_checking")).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
                            } else if let r = result, !r.ok || r.paths == 0 {
                                HStack(alignment: .top, spacing: 8) {
                                    Marker(ok: false).padding(.top, 5)
                                    Text(Self.problem(r)).fv(.bodySmall).foregroundStyle(Palette.error)
                                }
                            }
                        }
                        .frame(minHeight: 20)
                        if let r = result, Self.ended(r) {
                            Button(action: onSubscribe) { Text(L("subscribe")).fv(.connectLabel).frame(maxWidth: .infinity, minHeight: 52) }
                                .actionStyle(prominent: false)
                        }
                    }
                    .id("answer")

                    Button {
                        Task { await check() }
                    } label: {
                        Text(L("code_sign_in")).fv(.connectLabel).frame(maxWidth: .infinity, minHeight: 52)
                    }
                    .actionStyle(prominent: true).tint(Palette.primary).foregroundStyle(Palette.onPrimary)
                    .disabled(source.isEmpty || checking)
                    DataNotice()
                }
                .padding(24)
            }
            // At the largest text sizes the answer is below the edge of the sheet.
            .onChange(of: result != nil) { if result != nil { withAnimation { scroll.scrollTo("answer") } } }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Palette.surfaceContainerHigh)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Palette.surfaceContainerHigh)
        .onAppear {
            input = initial
            focused = initial.isEmpty
            if autoCheck { Task { await check() } }
        }
    }

    private func check() async {
        guard !source.isEmpty, !checking else { return }
        checking = true
        #if DEBUG
            let r = if let answer = DebugHooks.codeAnswer { answer } else { await CoreBridge.importCatalogue(source) }
        #else
            let r = await CoreBridge.importCatalogue(source)
        #endif
        checking = false
        if r.ok && r.paths > 0 {
            onSave(r.source, r)
            dismiss()
        } else {
            result = r
        }
    }

    /// Whether the code will not work again by itself, so that a new subscription is offered; one at its limit will.
    static func ended(_ r: Fetched) -> Bool {
        #if ORDEN_CODE
            OrdenMirror.ended("https://joinorden.com/hsub/", r.error)
        #else
            false
        #endif
    }

    /// Orden's refusal of a code in plain words, nil when `error` is none; `ended` when its term is over. The home screen
    /// says it too, when a start or its retries met one.
    static func refusal(_ error: String) -> (text: String, ended: Bool)? {
        #if ORDEN_CODE
            switch OrdenMirror.refusalWord("https://joinorden.com/hsub/", error) {
            case "expired": return (L("code_ended"), true)
            case "revoked": return (L("code_unknown"), false)
            case "monthly_limit": return (L("code_month_spent"), false)
            case "daily_limit": return (L("code_day_spent"), false)
            default: break
            }
        #endif
        return nil
    }

    /// Why the code was not taken, in plain words: no code in what was entered, Orden refused it (ended, unknown, or at
    /// its limit), or the network.
    static func problem(_ r: Fetched) -> String {
        if r.error == CoreBridge.notACode { return L("code_invalid") }
        if let refused = refusal(r.error) { return refused.text }
        if r.ok { return L("reason_no_paths") }
        return CatalogueProblem(error: r.error).map { $0.unread ? L("import_unread") : L("import_failed", $0.reason) } ?? L("reason_other")
    }
}

/// The idea in four sentences.
struct HowItWorksSheet: View {
    var body: some View {
        SheetPage(title: L("how_it_works")) {
            ForEach(["how_1", "how_2", "how_3", "how_4"], id: \.self) {
                Text(L($0)).fv(.bodySmall).foregroundStyle(Palette.onSurface)
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct LicensesSheet: View {
    private let blocks: [String] = {
        guard let url = Bundle.main.url(forResource: "licenses", withExtension: "txt"),
            let text = try? String(contentsOf: url, encoding: .utf8)
        else { return [] }
        return text.components(separatedBy: "\n==== ").enumerated().map { i, b in (i == 0 ? b : "==== " + b).trimmingCharacters(in: .whitespacesAndNewlines) }
    }()

    var body: some View {
        SheetPage(title: L("licenses")) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                Text(block).font(.caption2.monospaced()).foregroundStyle(Palette.onSurface)
            }
        }
    }
}

/// Apple's standard licence agreement, which the subscription is sold under.
let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!

/// Farvater One's subscription: what it gives, the plans with their price and period from the App Store, buy,
/// restore, the terms. A bought plan signs the app in with the code Orden's server opens for it.
struct SubscribeSheet: View {
    let onCode: () -> Void
    @Environment(SubscriptionStore.self) private var store
    @Environment(\.openURL) private var openURL

    var body: some View {
        SheetPage(title: L("sub_title")) {
            Text(L("sub_lead")).fv(.body).foregroundStyle(Palette.onSurfaceVariant)
            VStack(alignment: .leading, spacing: 12) {
                feature("checkmark.seal", L("sub_feature_proof"))
                feature("point.3.connected.trianglepath.dotted", L("sub_feature_paths"))
                feature("receipt", L("sub_feature_receipts"))
                feature("gauge.with.dots.needle.67percent", L("sub_limits"))
                #if ORDEN_CODE
                    feature("calendar.badge.plus", L("sub_feature_days"))
                #endif
            }
            DataNotice()
            if store.products.isEmpty {
                if store.unavailable {
                    Text(L("sub_unavailable")).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
                    Button(L("sub_retry")) { Task { await store.loadProducts() } }.fv(.label).tint(Palette.primary)
                } else {
                    ProgressView()
                }
            }
            ForEach(store.products, id: \.id) { product in
                Button {
                    Task { await store.buy(product) }
                } label: {
                    VStack(spacing: 2) {
                        Text(Self.plan(product)).fv(.connectLabel)
                        Text(Self.price(product)).fv(.caption)
                    }
                    .frame(maxWidth: .infinity, minHeight: 56)
                }
                .actionStyle(prominent: true).tint(Palette.primary).foregroundStyle(Palette.onPrimary)
                .disabled(store.busy)
            }
            if store.busy { ProgressView() }
            if let problem = store.problem {
                HStack(alignment: .top, spacing: 8) {
                    Marker(ok: false).padding(.top, 5)
                    Text(Self.explain(problem)).fv(.bodySmall).foregroundStyle(Palette.error)
                }
            }
            if !store.entering, let code = store.lastCode {
                Text(L("sub_code_kept", code)).fv(.bodySmall).foregroundStyle(Palette.onSurface).textSelection(.enabled)
            }
            Text(L("sub_renewal")).fv(.caption).foregroundStyle(Palette.onSurfaceVariant)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 16) {
                    TextLink(title: L("sub_restore")) { Task { await store.restore() } }.disabled(store.busy)
                    TextLink(title: L("sub_have_code"), action: onCode)
                }
                .fv(.label).tint(Palette.primary)
                HStack(spacing: 16) {
                    TextLink(title: L("sub_terms")) { openURL(termsURL) }
                    TextLink(title: L("privacy")) { openURL(privacyURL) }
                }
                .fv(.caption).tint(Palette.onSurfaceVariant)
            }
        }
        .presentationDetents([.large])
        .task { if store.products.isEmpty { await store.loadProducts() } }
    }

    static func explain(_ problem: SubscriptionStore.Problem) -> String {
        switch problem {
        case .server: L("sub_server")
        case .pending: L("sub_pending")
        case .store: L("sub_store")
        case .unverified: L("sub_unverified")
        case .unavailable: L("sub_unavailable")
        case .nothing: L("sub_nothing")
        }
    }

    /// "1 month" / "1 year", from the App Store's period.
    static func plan(_ p: Product) -> String {
        guard let period = p.subscription?.subscriptionPeriod else { return p.displayName }
        return period.unit == .year ? L("sub_plan_year") : L("sub_plan_month")
    }

    /// "249,00 ₽ a month", in the storefront's currency.
    static func price(_ p: Product) -> String {
        p.subscription?.subscriptionPeriod.unit == .year ? L("sub_price_year", p.displayPrice) : L("sub_price_month", p.displayPrice)
    }

    private func feature(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).symbolFont(16, .semibold).foregroundStyle(Palette.primary).frame(width: 24)
            Text(text).fv(.bodySmall).foregroundStyle(Palette.onSurface)
        }
    }
}

/// The auto-connect rules. Every change goes into the VPN configuration at once (`apply`).
struct RulesSheet: View {
    let apply: () -> Void
    @Environment(RulesStore.self) private var rules
    @State private var name = ""
    @State private var noCurrent = false
    @FocusState private var focused: Bool

    private var typed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        SheetPage(title: L("rules")) {
            Text(L("rules_lead")).fv(.body).foregroundStyle(Palette.onSurfaceVariant)
            VStack(spacing: 8) {
                toggle(L("rules_cellular"), on: rules.cellular) { rules.set(cellular: $0) }
                toggle(L("rules_wifi"), on: rules.wifi) { rules.set(wifi: $0) }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(L("rules_trusted")).fv(.label).foregroundStyle(Palette.onSurface)
                Text(L("rules_trusted_hint")).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
                ForEach(rules.trusted, id: \.self) { ssid in
                    HStack {
                        Text(ssid).fv(.body).foregroundStyle(Palette.onSurface)
                        Spacer()
                        Button {
                            rules.distrust(ssid)
                            apply()
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .tint(Palette.error)
                        .accessibilityLabel(L("rules_remove"))
                    }
                }
                Button(L("rules_add_current")) { Task { await addCurrent() } }.fv(.label).tint(Palette.primary)
                if noCurrent {
                    Text(L("rules_no_current")).fv(.caption).foregroundStyle(Palette.onSurfaceVariant)
                }
                HStack(spacing: 8) {
                    TextField(L("rules_name"), text: $name)
                        .fv(.body).foregroundStyle(Palette.onSurface)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($focused)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(Palette.surfaceContainerLowest, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                                .strokeBorder(focused ? Palette.primary : Palette.outline, lineWidth: focused ? 2 : 1)
                        )
                    Button(L("rules_add")) {
                        rules.trust(typed)
                        name = ""
                        apply()
                    }
                    .fv(.label).tint(Palette.primary)
                    .disabled(typed.isEmpty)
                }
            }
            Text(L("rules_pause")).fv(.caption).foregroundStyle(Palette.onSurfaceVariant)
        }
        .presentationDetents([.large])
    }

    private func toggle(_ title: String, on: Bool, set: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { on }, set: { set($0); apply() })) {
            Text(title).fv(.body).foregroundStyle(Palette.onSurface)
        }
        .tint(Palette.primary)
    }

    /// iOS tells the current network's name to an app that holds a VPN configuration (and the Wi-Fi
    /// information entitlement); before the first connection it doesn't.
    private func addCurrent() async {
        guard let ssid = await NEHotspotNetwork.fetchCurrent()?.ssid, !ssid.isEmpty else {
            noCurrent = true
            return
        }
        noCurrent = false
        rules.trust(ssid)
        apply()
    }
}

/// The sites the core reaches around the tunnel. Taken in one go when the sheet closes: a running tunnel takes
/// them by reconnecting, and a reconnect per tap would cut the person off again and again.
struct DirectSection: View {
    let apply: () -> Void
    @Environment(DirectStore.self) private var direct
    @State private var name = ""
    @State private var invalid = false
    @State private var opened: [String]?
    @State private var listOpen = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("direct_lead")).fv(.body).foregroundStyle(Palette.onSurfaceVariant)
            Text(L("direct_ru")).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
            DisclosureGroup(isExpanded: $listOpen) {
                Text(Core.homeSites.joined(separator: ", ")).fv(.caption).foregroundStyle(Palette.onSurfaceVariant)
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
            } label: {
                Text(L("direct_list", Core.homeSites.count)).fv(.label).foregroundStyle(Palette.primary)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .tint(Palette.primary)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(direct.names, id: \.self) { site in
                    HStack {
                        Text(site).fv(.body).foregroundStyle(Palette.onSurface)
                        Spacer()
                        Button {
                            direct.remove(site)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .tint(Palette.error)
                        .accessibilityLabel(L("rules_remove"))
                    }
                }
                HStack(spacing: 8) {
                    TextField(L("direct_name"), text: $name, axis: .vertical)
                        .lineLimit(1...4)
                        .fv(.body).foregroundStyle(Palette.onSurface)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .keyboardType(.URL)
                        .focused($focused)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(Palette.surfaceContainerLowest, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                                .strokeBorder(focused ? Palette.primary : Palette.outline, lineWidth: focused ? 2 : 1)
                        )
                        .onChange(of: name) { invalid = false }
                    Button(L("rules_add")) {
                        if direct.add(name) {
                            name = ""
                        } else {
                            invalid = true
                        }
                    }
                    .fv(.label).tint(Palette.primary)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if invalid {
                    Text(L("direct_invalid")).fv(.caption).foregroundStyle(Palette.error)
                }
            }
            Text(L("direct_ios")).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
            Text(L("direct_apply")).fv(.caption).foregroundStyle(Palette.onSurfaceVariant)
        }
        // A running tunnel takes the changed sites once, when the tab is left, not after each one.
        .onAppear { opened = direct.names }
        .onDisappear { if let opened, opened != direct.names { apply() } }
    }
}

/// A sheet with a title, scrolling content and a close button.
struct SheetPage<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) { content }
                    .padding(.horizontal, 24).padding(.bottom, 24)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Palette.surfaceContainerHigh)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(L("close")) { dismiss() }.tint(Palette.primary) }
            }
        }
        .presentationBackground(Palette.surfaceContainerHigh)
    }
}

/// The receipt history as a JSON file, built when the share sheet asks for it.
struct ReceiptsExport: Transferable {
    let fetch: @Sendable () async -> Data

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .json) { export in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("farvater-receipts.json")
            try await export.fetch().write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}
