#if DEBUG
    import Foundation

    /// Debug builds only: drive the app from launch arguments when testing on a device without touching it.
    /// `-catalogue <link or text>` imports a catalogue (after the same check as the import sheet);
    /// `-connect YES` connects once it is there. The first connection still needs the person to allow the VPN.
    /// `-killcore <seconds>` then stops the extension's core that much later, leaving its packet loop up:
    /// the watchdog must take the tunnel down. `-demo YES` runs the core in the app instead of connecting, for the
    /// simulator: the live chart then shows what traffic sent from the Mac through its SOCKS door does. `-pro YES|NO` grants or takes Pro without the App Store, kept
    /// until changed, so the Shortcuts actions see it too.
    enum DebugHooks {
        nonisolated static var forcedPro: Bool? {
            let d = UserDefaults.standard
            if d.object(forKey: "pro") != nil { d.set(d.bool(forKey: "pro"), forKey: "debug.pro") }
            return d.object(forKey: "debug.pro") as? Bool
        }

        /// SwiftUI reruns the view's task when iOS rebuilds the scene; the arguments act once per launch.
        @MainActor private static var ran = false

        @MainActor
        static func run(
            catalogue: CatalogueStore, connect: () -> Void, killCore: () async -> Void, demo: @escaping (String) async -> Void
        ) async {
            guard !ran else { return }
            ran = true
            let args = UserDefaults.standard
            if let source = args.string(forKey: "catalogue"), !source.isEmpty, source != catalogue.source {
                let f = source.isURL ? await CoreBridge.fetch(source) : await CoreBridge.validate(source)
                if f.ok { catalogue.save(0, source: source, fetched: f) }
            }
            if args.bool(forKey: "connect"), catalogue.present { connect() }
            if args.bool(forKey: "demo"), let text = catalogue.entries.first?.saved { Task { await demo(text) } }
            let kill = args.double(forKey: "killcore")
            if kill > 0 {
                try? await Task.sleep(for: .seconds(kill))
                await killCore()
            }
        }
    }
#endif
