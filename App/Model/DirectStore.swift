import Foundation
import Observation

/// Sites that go straight to the network, around the tunnel (banks that refuse foreign addresses, say): the core
/// reaches them over the phone's own network. iOS lets only managed apps (MDM) have their own VPN, so the choice
/// is by site, not by app. Names as the core reads them (`CoreBridge.directNames`), kept in the app's defaults.
@MainActor
@Observable
final class DirectStore {
    private(set) var names: [String]

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        names = defaults.stringArray(forKey: "direct.names") ?? []
    }

    /// Adds the sites in what was typed or pasted; false when it held no site at all.
    @discardableResult
    func add(_ input: String) -> Bool {
        let found = CoreBridge.directNames(input)
        let new = found.filter { !names.contains($0) }
        if !new.isEmpty {
            names += new
            defaults.set(names, forKey: "direct.names")
        }
        return !found.isEmpty
    }

    func remove(_ name: String) {
        names.removeAll { $0 == name }
        defaults.set(names, forKey: "direct.names")
    }
}
