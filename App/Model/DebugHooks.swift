#if DEBUG
    import Foundation

    /// Debug builds only: drive the app from launch arguments when testing on a device without touching it.
    /// `-catalogue <access code>` signs in with a code (after the same check as the sign-in sheet);
    /// `-connect YES` connects once it is there. The first connection still needs the person to allow the VPN.
    /// `-killcore <seconds>` then stops the extension's core that much later, leaving its packet loop up:
    /// the watchdog must take the tunnel down. `-demo YES` runs the core in the app instead of connecting, for the
    /// simulator, and opens a few pages through it for the receipts. With no code signed in it takes the guest
    /// catalogue of the check. `-codeanswer "catalogue: HTTP 403: expired"` with `-sheet code` has the sign-in sheet take
    /// that for the server's answer to the code.
    enum DebugHooks {
        /// SwiftUI reruns the view's task when iOS rebuilds the scene; the arguments act once per launch.
        @MainActor private static var ran = false

        static var codeAnswer: Fetched? { UserDefaults.standard.string(forKey: "codeanswer").map { Fetched(error: $0) } }

        @MainActor
        static func run(
            catalogue: CatalogueStore, connect: () -> Void, killCore: () async -> Void, demo: @escaping (String) async -> Void
        ) async {
            guard !ran else { return }
            ran = true
            let args = UserDefaults.standard
            if let source = args.string(forKey: "catalogue"), !source.isEmpty, source != catalogue.source {
                let f = await CoreBridge.importCatalogue(source)
                if f.ok { catalogue.save(source: f.source, fetched: f) }
            }
            if args.bool(forKey: "connect"), catalogue.present { connect() }
            if args.bool(forKey: "demo") {
                let saved = catalogue.entries.first?.saved
                Task {
                    var text = saved
                    if text == nil { text = await guest() }
                    if let text { await demo(text) }
                }
            }
            let kill = args.double(forKey: "killcore")
            if kill > 0 {
                try? await Task.sleep(for: .seconds(kill))
                await killCore()
            }
        }

        private static func guest() async -> String? {
            await Task.detached {
                RouteCheck.guestURLs.lazy.map { Fetched(JSONObject(json: Core.importCatalogue($0))) }.first { $0.ok }?.text
            }.value
        }
    }
#endif
