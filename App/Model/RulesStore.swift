import Foundation
import NetworkExtension
import Observation

/// Farvater Pro's auto-connect rules, carried out by iOS itself (VPN On Demand), even while the app is closed:
/// connect on mobile data and on Wi-Fi, turn off on trusted Wi-Fi networks. Kept in the app's defaults.
@MainActor
@Observable
final class RulesStore {
    private(set) var cellular: Bool
    private(set) var wifi: Bool
    private(set) var trusted: [String]

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        cellular = defaults.bool(forKey: "rules.cellular")
        wifi = defaults.bool(forKey: "rules.wifi")
        trusted = defaults.stringArray(forKey: "rules.trusted") ?? []
    }

    func set(cellular: Bool) {
        self.cellular = cellular
        defaults.set(cellular, forKey: "rules.cellular")
    }

    func set(wifi: Bool) {
        self.wifi = wifi
        defaults.set(wifi, forKey: "rules.wifi")
    }

    func trust(_ ssid: String) {
        let s = ssid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !trusted.contains(s) else { return }
        trusted.append(s)
        defaults.set(trusted, forKey: "rules.trusted")
    }

    func distrust(_ ssid: String) {
        trusted.removeAll { $0 == ssid }
        defaults.set(trusted, forKey: "rules.trusted")
    }

    var rules: [NEOnDemandRule] { Self.rules(cellular: cellular, wifi: wifi, trusted: trusted) }

    /// iOS takes the first rule that matches: trusted Wi-Fi turns the tunnel off, the chosen networks bring it
    /// up, anything else leaves it as the person set it. Nothing chosen: no rules, so trusted networks alone
    /// change nothing.
    nonisolated static func rules(cellular: Bool, wifi: Bool, trusted: [String]) -> [NEOnDemandRule] {
        guard cellular || wifi else { return [] }
        var out: [NEOnDemandRule] = []
        if !trusted.isEmpty {
            let off = NEOnDemandRuleDisconnect()
            off.interfaceTypeMatch = .wiFi
            off.ssidMatch = trusted
            out.append(off)
        }
        if wifi {
            let on = NEOnDemandRuleConnect()
            on.interfaceTypeMatch = .wiFi
            out.append(on)
        }
        if cellular {
            let on = NEOnDemandRuleConnect()
            on.interfaceTypeMatch = .cellular
            out.append(on)
        }
        out.append(NEOnDemandRuleIgnore())
        return out
    }
}
