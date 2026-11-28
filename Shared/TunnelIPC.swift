import Foundation

/// The app and the tunnel extension talk through `sendProviderMessage`: the app asks, the extension answers
/// with a JSON snapshot of its state. While bring-up fails, the extension stops with an `NSError` in
/// `TunnelIPC.errorDomain` whose code is a `FailReason`; the app reads it back with `fetchLastDisconnectError`.
enum TunnelIPC {
    static let errorDomain = "app.farvater.tunnel"
    /// The code the extension stops with when it was asked to stop: not a failure.
    static let stoppedCode = 0

    /// Keys of the catalogues the app hands the extension in `providerConfiguration`: lists, side by side.
    static let sourcesKey = "sources"
    static let savedListKey = "saved_list"
    /// The single catalogue of a configuration saved by version 0.1.0 (1); iOS may still start the tunnel from one.
    static let sourceKey = "source"
    static let savedKey = "saved"
    /// The sites the core connects to around every path, over the phone's own network (`MobileSetDirect`).
    static let directKey = "direct"

    /// The catalogues in a `providerConfiguration`, in order: each source with its saved copy ("" when none).
    static func catalogues(_ conf: [String: Any]) -> [(source: String, saved: String)] {
        guard let sources = conf[sourcesKey] as? [String] else {
            guard let source = conf[sourceKey] as? String, !source.isEmpty else { return [] }
            return [(source, conf[savedKey] as? String ?? "")]
        }
        let saved = conf[savedListKey] as? [String] ?? []
        return sources.enumerated().compactMap { i, source in
            source.isEmpty ? nil : (source, i < saved.count ? saved[i] : "")
        }
    }

    /// Requests. "state" is the full snapshot; "progress" is the cheap one polled during the delivery proof;
    /// "receipts" carries the whole receipt history (the journal export); "traffic" has the tunnel count the bytes
    /// it carried up to now (`TrafficLog`) and answers with nothing.
    enum Op: String {
        case state, progress, receipts, traffic
        #if DEBUG
            /// Debug builds only: stops the core and leaves the packet loop up, as a crashed core would.
            case die
        #endif
    }

    static func request(_ op: Op) -> Data { Data("{\"op\":\"\(op.rawValue)\"}".utf8) }
}

/// Where bring-up is; the extension reports it, the app draws it.
enum TunnelPhase: String {
    case loading, proving, on
}

/// Why the tunnel stopped on its own. `permission` never leaves the app: the extension can't see a refused consent.
enum FailReason: Int, Equatable {
    case noCatalogue = 1, catalogue, establish, tunnel, coreDied, permission
}
