import FarvaterCore
import Foundation
import Observation

/// The person's catalogue. `source` is what they entered: a URL or the catalogue text itself. `saved` is
/// the copy that passed the check on import, which the tunnel starts from when the URL is unreachable and
/// it has no fresher copy of its own. Kept in the app's container, excluded from backups (the link is a secret).
@MainActor
@Observable
final class CatalogueStore {
    private(set) var source: String?
    private(set) var saved = ""
    private(set) var title = ""
    private(set) var paths = 0
    /// When the catalogue was last saved or refreshed from its URL (ms since 1970).
    private(set) var updatedMs: Int64 = 0

    var present: Bool { source != nil }

    private let file: URL?

    init(file: URL? = CatalogueStore.defaultFile) {
        self.file = file
        guard let file, let data = try? Data(contentsOf: file) else { return }
        let o = JSONObject(data: data)
        if !o.string("source").isEmpty { source = o.string("source") }
        saved = o.string("saved")
        title = o.string("title")
        paths = Int(o.int("paths"))
        updatedMs = o.int("updated_ms")
    }

    func save(source: String, fetched: Fetched) {
        self.source = source
        saved = fetched.text
        title = fetched.title
        paths = fetched.paths
        updatedMs = Self.nowMs
        write()
    }

    /// The tunnel loaded the catalogue from its address again.
    func refreshed(title: String, paths: Int, atMs: Int64) {
        guard atMs > updatedMs else { return }
        if !title.isEmpty { self.title = title }
        self.paths = paths
        updatedMs = atMs
        write()
    }

    private func write() {
        guard var file else { return }
        let o: [String: Any] = [
            "source": source ?? "", "saved": saved, "title": title, "paths": paths, "updated_ms": updatedMs,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: o) else { return }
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
    static func fetch(_ url: String) async -> Fetched {
        await Task.detached { Fetched(JSONObject(json: MobileFetchCatalogue(url))) }.value
    }

    static func validate(_ text: String) async -> Fetched {
        var f = await Task.detached { Fetched(JSONObject(json: MobileValidateCatalogue(text))) }.value
        f.text = text
        return f
    }

    static var version: String { MobileVersion() }
}
