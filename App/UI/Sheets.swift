import NetworkExtension
import SwiftUI
import UniformTypeIdentifiers

/// Paste a catalogue link, share links, or a catalogue; check it, then save.
struct ImportSheet: View {
    let initial: String
    let onSave: (String, Fetched) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @State private var checking = false
    @State private var result: Fetched?
    @FocusState private var focused: Bool

    private var source: String { input.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("catalogue")).fv(.title).foregroundStyle(Palette.onSurface)
            VStack(alignment: .leading, spacing: 6) {
                Text(L("import_hint")).fv(.caption).foregroundStyle(Palette.onSurfaceVariant)
                TextEditor(text: $input)
                    .fv(.metric).foregroundStyle(Palette.onSurface)
                    .scrollContentBackground(.hidden)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .frame(minHeight: 54, maxHeight: 160)
                    .focused($focused)
                    .onChange(of: input) { result = nil }
                HStack {
                    Spacer()
                    PasteButton(payloadType: String.self) { strings in
                        guard let text = strings.first?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return }
                        input = text
                    }
                    .buttonBorderShape(.capsule).labelStyle(.titleAndIcon).tint(Palette.secondaryContainer)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(Palette.surfaceContainerLowest, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .strokeBorder(focused ? Palette.primary : Palette.outline, lineWidth: focused ? 2 : 1)
            )
            .onTapGesture { focused = true }

            Group {
                if checking {
                    Text(L("import_checking")).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
                } else if let r = result, r.ok {
                    HStack(spacing: 8) {
                        Marker(ok: true)
                        Text([r.title, L("paths_count", r.paths)].filter { !$0.isEmpty }.joined(separator: " · "))
                            .fv(.bodySmall).foregroundStyle(Palette.onSurface)
                    }
                } else if let r = result {
                    HStack(alignment: .top, spacing: 8) {
                        Marker(ok: false).padding(.top, 5)
                        Text(CatalogueProblem(error: r.error).map { L("import_failed", $0.reason) } ?? L("reason_other"))
                            .fv(.bodySmall).foregroundStyle(Palette.error)
                    }
                }
            }
            .frame(minHeight: 20)

            HStack(spacing: 8) {
                Spacer()
                Button(L("import_check")) { Task { await check() } }
                    .fv(.label).tint(Palette.primary)
                    .disabled(source.isEmpty || checking)
                Button {
                    if let r = result { onSave(r.source, r) }
                    dismiss()
                } label: {
                    Text(L("import_save")).fv(.label).padding(.horizontal, 8)
                }
                .buttonStyle(.borderedProminent).tint(Palette.primary).foregroundStyle(Palette.onPrimary)
                .disabled(!(result?.ok ?? false) || (result?.paths ?? 0) == 0)
            }
        }
        .padding(24)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Palette.surfaceContainerHigh)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Palette.surfaceContainerHigh)
        .onAppear { input = initial }
    }

    private func check() async {
        checking = true
        let s = source
        result = await CoreBridge.importCatalogue(s)
        checking = false
    }
}

/// The idea in four sentences, and where the core's source lives.
struct HowItWorksSheet: View {
    var body: some View {
        SheetPage(title: L("how_it_works")) {
            ForEach(["how_1", "how_2", "how_3", "how_4"], id: \.self) {
                Text(L($0)).fv(.bodySmall).foregroundStyle(Palette.onSurface)
            }
            Text(L("how_core")).fv(.metricSmall).foregroundStyle(Palette.onSurfaceVariant).textSelection(.enabled)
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
                Text(block).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.onSurface)
            }
        }
    }
}

/// Farvater Pro: a thank-you to the studio, what it unlocks, the price from the App Store, buy and restore.
struct ProSheet: View {
    @Environment(ProStore.self) private var store
    #if DEBUG
        // -proPrice "$4.99" draws the buy button without the App Store: the review screenshot of the purchase.
        private let price = UserDefaults.standard.string(forKey: "proPrice")
    #else
        private let price: String? = nil
    #endif

    var body: some View {
        SheetPage(title: L("pro")) {
            Text(L("pro_lead")).fv(.body).foregroundStyle(Palette.onSurfaceVariant)
            VStack(alignment: .leading, spacing: 12) {
                feature("square.stack.3d.up", L("pro_catalogues"))
                feature("dot.radiowaves.left.and.right", L("pro_rules"))
                feature("wand.and.rays", L("pro_shortcuts"))
                feature("square.grid.2x2", L("pro_widget"))
            }
            Text(L("pro_free")).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
            if store.isPro {
                HStack(spacing: 8) {
                    Marker(ok: true)
                    Text(L("pro_owned")).fv(.bodySmall).foregroundStyle(Palette.onSurface)
                }
            } else if let price = store.product?.displayPrice ?? self.price {
                Button {
                    Task { await store.buy() }
                } label: {
                    Text(L("pro_buy", price)).fv(.connectLabel).frame(maxWidth: .infinity, minHeight: 52)
                }
                .buttonStyle(.borderedProminent).tint(Palette.primary).foregroundStyle(Palette.onPrimary)
                .disabled(store.busy)
            } else if store.unavailable {
                Text(L("pro_unavailable")).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
            } else {
                ProgressView()
            }
            if !store.isPro {
                Button(L("pro_restore")) { Task { await store.restore() } }.fv(.label).tint(Palette.primary).disabled(store.busy)
            }
        }
        .presentationDetents([.medium, .large])
        .task { if store.product == nil { await store.loadProduct() } }
    }

    private func feature(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.primary).frame(width: 24)
            Text(text).fv(.bodySmall).foregroundStyle(Palette.onSurface)
        }
    }
}

/// The catalogues the core picks paths from: the main one, and with Farvater Pro more beside it.
struct CataloguesSheet: View {
    let onEdit: (Int) -> Void
    let onAdd: () -> Void
    let onRemove: (Int) -> Void
    @Environment(CatalogueStore.self) private var catalogue
    @Environment(ProStore.self) private var pro

    var body: some View {
        SheetPage(title: L("catalogues")) {
            Text(L("catalogues_lead")).fv(.body).foregroundStyle(Palette.onSurfaceVariant)
            ForEach(Array(catalogue.entries.enumerated()), id: \.offset) { i, entry in
                row(i, entry)
            }
            Button(action: onAdd) { Label(L("catalogues_add"), systemImage: "plus") }.fv(.label).tint(Palette.primary)
            if !pro.isPro {
                Text(L("catalogues_pro")).fv(.caption).foregroundStyle(Palette.onSurfaceVariant)
            }
            #if ORDEN_JOURNAL  // off since 16.11.2026 (App Store 5.4): never defined
                if JournalConsent.applies(catalogue.entries.map(\.source)) {
                    Button { JournalConsent.shared.asking = true } label: {
                        Label(J(JournalConsent.shared.answer == true ? "row_on" : "row_off"), systemImage: "list.bullet.clipboard")
                    }
                    .fv(.label).tint(Palette.primary)
                }
            #endif
        }
        #if ORDEN_JOURNAL  // off since 16.11.2026 (App Store 5.4): never defined
            .journalConsentAgain()
        #endif
        .presentationDetents([.large])
    }

    private func row(_ i: Int, _ entry: CatalogueEntry) -> some View {
        HStack(spacing: 8) {
            Button { onEdit(i) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.name(entry)).fv(.label).foregroundStyle(Palette.onSurface).lineLimit(1)
                    Text(detail(i, entry)).fv(.caption).foregroundStyle(Palette.onSurfaceVariant)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if catalogue.entries.count > 1 {
                Button { onRemove(i) } label: { Image(systemName: "minus.circle") }
                    .tint(Palette.error)
                    .accessibilityLabel(L("catalogues_remove"))
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Palette.surfaceContainerLowest, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    private func detail(_ i: Int, _ entry: CatalogueEntry) -> String {
        if i > 0 && !pro.isPro { return L("catalogues_unused") }
        var parts = [L("paths_count", entry.paths)]
        if entry.updatedMs > 0 { parts.append(L("catalogues_updated", Fmt.clock(entry.updatedMs))) }
        return parts.joined(separator: " · ")
    }

    /// The catalogue's own title; a plain subscription has none, so its address's host.
    private static func name(_ entry: CatalogueEntry) -> String {
        if !entry.title.isEmpty { return entry.title }
        if entry.source.isURL, let host = URL(string: entry.source)?.host { return host }
        return L("catalogue_pasted")
    }
}

/// Farvater Pro's auto-connect rules. Every change goes into the VPN configuration at once (`apply`).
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
struct DirectSheet: View {
    let apply: () -> Void
    @Environment(DirectStore.self) private var direct
    @State private var name = ""
    @State private var invalid = false
    @State private var opened: [String]?
    @FocusState private var focused: Bool

    var body: some View {
        SheetPage(title: L("direct")) {
            Text(L("direct_lead")).fv(.body).foregroundStyle(Palette.onSurfaceVariant)
            Text(L("direct_ru")).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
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
        .presentationDetents([.large])
        .onAppear { if opened == nil { opened = direct.names } }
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
