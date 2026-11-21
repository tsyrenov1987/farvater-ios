import FarvaterCore
import Foundation
import Observation

/// One catalogue. `source` is what the person entered: a URL or the catalogue text itself. `saved` is the
/// copy that passed the check on import, which the tunnel starts from when the URL is unreachable and it has
/// no fresher copy of its own.
struct CatalogueEntry: Equatable {
    var source: String
    var saved: String
    var title: String
    var paths: Int
    /// When it was last saved or refreshed from its URL (ms since 1970).
    var updatedMs: Int64
    /// The provider's account details from the last fetch, as the core's JSON (see `Provider`).
    var provider = ""
}

/// The person's catalogues: the first is the main one, the others come with Farvater Pro and the core picks
/// paths from all of them at once. Kept in the app's container, excluded from backups (links are secrets).
@MainActor
@Observable
final class CatalogueStore {
    private(set) var entries: [CatalogueEntry] = []

    var present: Bool { !entries.isEmpty }
    /// The main catalogue's source.
    var source: String? { entries.first?.source }
    var paths: Int { entries.reduce(0) { $0 + $1.paths } }
    /// When the stalest catalogue was last updated.
    var updatedMs: Int64 { entries.map(\.updatedMs).filter { $0 > 0 }.min() ?? 0 }

    /// What the tunnel takes: every catalogue with Pro, the main one without.
    func inUse(pro: Bool) -> [CatalogueEntry] { pro ? entries : Array(entries.prefix(1)) }

    private let file: URL?

    init(file: URL? = CatalogueStore.defaultFile) {
        self.file = file
        guard let file, let data = try? Data(contentsOf: file) else { return }
        let o = JSONObject(data: data)
        // Version 0.1.0 (1) kept a single catalogue at the top level.
        let list = o.raw["catalogues"] == nil ? [o] : o.objects("catalogues")
        entries = list.filter { !$0.string("source").isEmpty }.map {
            CatalogueEntry(
                source: $0.string("source"), saved: $0.string("saved"), title: $0.string("title"), paths: Int($0.int("paths")),
                updatedMs: $0.int("updated_ms"), provider: $0.string("provider"))
        }
    }

    /// Replaces the catalogue at `index`, or adds one (nil); the same source entered again replaces itself.
    func save(_ index: Int?, source: String, fetched: Fetched) {
        let entry = CatalogueEntry(source: source, saved: fetched.text, title: fetched.title, paths: fetched.paths, updatedMs: Self.nowMs,
            provider: fetched.provider)
        if let i = index.flatMap({ entries.indices.contains($0) ? $0 : nil }) ?? entries.firstIndex(where: { $0.source == source }) {
            entries[i] = entry
            // The same source elsewhere in the list: one copy is enough.
            entries = entries.enumerated().filter { $0.offset == i || $0.element.source != source }.map(\.element)
        } else {
            entries.append(entry)
        }
        write()
    }

    /// The last one can't go: it is replaced instead.
    func remove(at index: Int) {
        guard entries.count > 1, entries.indices.contains(index) else { return }
        entries.remove(at: index)
        write()
    }

    /// The tunnel loaded a catalogue from its address again.
    func refreshed(source: String, title: String, paths: Int, atMs: Int64) {
        guard let i = entries.firstIndex(where: { $0.source == source }), atMs > entries[i].updatedMs else { return }
        if !title.isEmpty { entries[i].title = title }
        entries[i].paths = paths
        entries[i].updatedMs = atMs
        write()
    }

    /// The provider's details fetched again for the subscription screen.
    func providerFetched(source: String, provider: String) {
        guard !provider.isEmpty, let i = entries.firstIndex(where: { $0.source == source }), entries[i].provider != provider else { return }
        entries[i].provider = provider
        write()
    }

    private func write() {
        guard var file else { return }
        let list: [[String: Any]] = entries.map {
            ["source": $0.source, "saved": $0.saved, "title": $0.title, "paths": $0.paths, "updated_ms": $0.updatedMs, "provider": $0.provider]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: ["catalogues": list]) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? file.setResourceValues(values)
    }

    nonisolated static var defaultFile: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("catalogue.json")
    }

    private static var nowMs: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
}

/// The core's catalogue checks, run in the app for the import sheet (off the main thread: they block).
enum CoreBridge {
    /// What was pasted where a catalogue goes: an access code (TestFlight builds) stands for its subscription link, and the core finds
    /// the link in anything else (bare, in another app's import link, in a message), or takes the catalogue text.
    static func importCatalogue(_ input: String) async -> Fetched {
        CoreDevice.set()
        #if ORDEN_CODE
        // Orden's mirrors in order, and when all of them are cut, the doors of Orden's signed list (SignedDoors).
        let link = AccessCode.link(input) ?? input
        return await Task.detached {
            var f = OrdenMirror.walk(link, ok: { (f: Fetched) in f.ok }, stop: { OrdenMirror.refused(link, $0.error) }, doors: SignedDoors.fetch) {
                Fetched(JSONObject(json: MobileImportCatalogue($0)))
            }
            if f.ok { f.source = OrdenMirror.kept(link, fetchedFrom: f.source) }
            return f
        }.value
        #else
        return await Task.detached { Fetched(JSONObject(json: MobileImportCatalogue(input))) }.value
        #endif
    }

    static var version: String { MobileVersion() }

    /// The site names the core keeps from what was typed or pasted ("https://Online.Sberbank.ru/x" becomes
    /// "online.sberbank.ru"); anything that is no site is left out.
    static func directNames(_ input: String) -> [String] {
        (try? JSONSerialization.jsonObject(with: Data(MobileDirectNames(input).utf8))) as? [String] ?? []
    }
}
