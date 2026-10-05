import Foundation

/// The app and the tunnel extension talk through `sendProviderMessage`: the app asks, the extension answers
/// with a JSON snapshot of its state. While bring-up fails, the extension stops with an `NSError` in
/// `TunnelIPC.errorDomain` whose code is a `FailReason`; the app reads it back with `fetchLastDisconnectError`.
enum TunnelIPC {
    static let errorDomain = "app.farvater.tunnel"
    /// The code the extension stops with when it was asked to stop: not a failure.
    static let stoppedCode = 0

    /// Keys of the catalogue the app hands the extension in `providerConfiguration`.
    static let sourceKey = "source"
    static let savedKey = "saved"

    /// Requests. "state" is the full snapshot; "progress" is the cheap one polled during the delivery proof;
    /// "receipts" carries the whole receipt history (the journal export).
    enum Op: String {
        case state, progress, receipts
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
