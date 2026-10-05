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
                    if let r = result { onSave(source, r) }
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
        result = s.isURL ? await CoreBridge.fetch(s) : await CoreBridge.validate(s)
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

/// Farvater Pro: what it adds, the price from the App Store, buy and restore.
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
                feature("square.and.arrow.up", L("pro_export"))
                feature("chevron.left.forwardslash.chevron.right", L("pro_support"))
            }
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
