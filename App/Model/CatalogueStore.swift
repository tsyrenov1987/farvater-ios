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
    /// When it said so (ms since 1970); 0: saved by a build that did not note it.
    var providerMs: Int64 = 0
}

/// The person's catalogue: the one Orden's access code stands for (Farvater One takes no other). Kept as a list of
/// one, the shape the tunnel takes. Kept in the app's container, excluded from backups (links are secrets).
@MainActor
@Observable
final class CatalogueStore {
    private(set) var entries: [CatalogueEntry] = []

    var present: Bool { !entries.isEmpty }
    /// The catalogue's source: Orden's subscription link of the code.
    var source: String? { entries.first?.source }
    var paths: Int { entries.reduce(0) { $0 + $1.paths } }
    /// When the catalogue was last updated.
    var updatedMs: Int64 { entries.map(\.updatedMs).filter { $0 > 0 }.min() ?? 0 }
    /// The access code in use, "ORDEN-XXXXX-XXXXX": what the provider said, or else the one in the link.
    var code: String? {
        guard let e = entries.first else { return nil }
        if let c = Provider(json: e.provider)?.code, !c.isEmpty { return c }
        #if ORDEN_CODE
            return AccessCode.code(e.source)
        #else
            return nil
        #endif
    }

    private let file: URL?

    init(file: URL? = CatalogueStore.defaultFile) {
        self.file = file
        guard let file, let data = try? Data(contentsOf: file) else { return }
        let o = JSONObject(data: data)
        // Version 0.1.0 (1) kept a single catalogue at the top level; builds before Farvater One kept several, of
        // which the first was the main one.
        let list = o.raw["catalogues"] == nil ? [o] : o.objects("catalogues")
        entries = list.filter { !$0.string("source").isEmpty }.prefix(1).map {
            CatalogueEntry(
                source: Self.link($0.string("source")), saved: $0.string("saved"), title: $0.string("title"), paths: Int($0.int("paths")),
                updatedMs: $0.int("updated_ms"), provider: $0.string("provider"),
                // Builds up to 117 did not keep when the account was told: it came with the catalogue.
                providerMs: $0.int("provider_ms", $0.int("updated_ms")))
        }
    }

    /// A source as Orden's own link of its code, the one form it is kept and compared in: builds before 117 could keep
    /// the address of a door they fetched it from, and a tunnel they started still tells of it so.
    private static func link(_ source: String) -> String {
        #if ORDEN_CODE
            return AccessCode.link(source) ?? source
        #else
            return source
        #endif
    }

    /// Takes the catalogue of a code entered or bought, in place of the one before.
    func save(source: String, fetched: Fetched) {
        entries = [CatalogueEntry(source: Self.link(source), saved: fetched.text, title: fetched.title, paths: fetched.paths, updatedMs: Self.nowMs,
            provider: fetched.provider, providerMs: Self.nowMs)]
        write()
    }

    /// The account was deleted: the code and its saved paths go, and the app is back at its first screen.
    func clear() {
        entries = []
        if let file { try? FileManager.default.removeItem(at: file) }
    }

    /// The tunnel loaded a catalogue from its address again. What the provider said with it counts too: without it the
    /// card of a renewed code kept the old end of the term while the tunnel ran on the new one (25.12.2026).
    func refreshed(source: String, title: String, paths: Int, atMs: Int64, provider: String = "") {
        guard let i = entries.firstIndex(where: { $0.source == Self.link(source) }), atMs > entries[i].updatedMs else { return }
        if !title.isEmpty { entries[i].title = title }
        entries[i].paths = paths
        entries[i].updatedMs = atMs
        if !provider.isEmpty, atMs > entries[i].providerMs {
            entries[i].provider = provider
            entries[i].providerMs = atMs
        }
        write()
    }

    /// The provider's details fetched again for the subscription screen.
    func providerFetched(source: String, provider: String) {
        guard !provider.isEmpty, let i = entries.firstIndex(where: { $0.source == Self.link(source) }) else { return }
        entries[i].provider = provider
        entries[i].providerMs = Self.nowMs
        write()
    }

    private func write() {
        guard var file else { return }
        let list: [[String: Any]] = entries.map {
            ["source": $0.source, "saved": $0.saved, "title": $0.title, "paths": $0.paths, "updated_ms": $0.updatedMs, "provider": $0.provider,
                "provider_ms": $0.providerMs]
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
    /// The error of an input that holds no access code.
    static let notACode = "not an access code"

    /// Farvater One signs in with Orden's access code only: the code, or a message or link that carries it, stands for
    /// its subscription link. Anything else (another provider's link, a catalogue's text) is refused, and so is the
    /// saved link of an older build that is no Orden link.
    static func importCatalogue(_ input: String) async -> Fetched {
        CoreDevice.set()
        #if ORDEN_CODE
        // Orden's mirrors in order, and when all of them are cut, the doors of Orden's signed list (SignedDoors).
        guard let link = AccessCode.link(input) else { return Fetched(error: notACode) }
        return await Task.detached {
            var f = OrdenMirror.walk(link, ok: { (f: Fetched) in f.ok }, stop: { OrdenMirror.refused(link, $0.error) }, doors: SignedDoors.fetch) {
                Fetched(JSONObject(json: Core.importCatalogue($0)))
            }
            // Known by its link, not by the door that answered this time.
            if f.ok { f.source = link }
            return f
        }.value
        #else
        return await Task.detached { Fetched(JSONObject(json: Core.importCatalogue(input))) }.value
        #endif
    }

    static var version: String { Core.version }

    /// The site names the core keeps from what was typed or pasted ("https://Online.Sberbank.ru/x" becomes
    /// "online.sberbank.ru"); anything that is no site is left out.
    static func directNames(_ input: String) -> [String] {
        Core.directNames(input)
    }
}
