import AppIntents
import NetworkExtension
import SwiftUI
import WidgetKit

/// The VPN switch for Control Center and the Lock Screen (iOS 18). It drives the configuration the app saved at
/// its last Connect, as the app's own button does; until the first Connect there is nothing to switch.
@available(iOS 18.0, *)
struct VpnControl: ControlWidget {
    static let kind = "app.farvater.control"

    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: Self.kind, provider: VpnControlValue()) { on in
            ControlWidgetToggle("control_name", isOn: on, action: SetVpnIntent()) { isOn in
                Label(isOn ? LocalizedStringKey("control_on") : "control_off", systemImage: isOn ? "lock.shield.fill" : "lock.shield")
            }
        }
        .displayName("control_name")
        .description("control_about")
    }
}

@available(iOS 18.0, *)
struct VpnControlValue: AppIntentControlValueProvider {
    func previewValue(configuration: VpnControlConfiguration) -> Bool { false }

    /// On while iOS runs the tunnel; whether delivery is proven yet is the app's and the widget's to say.
    func currentValue(configuration: VpnControlConfiguration) async throws -> Bool {
        guard let m = try await NETunnelProviderManager.loadAllFromPreferences().first else { return false }
        return [.connecting, .connected, .reasserting].contains(m.connection.status)
    }
}

@available(iOS 18.0, *)
struct VpnControlConfiguration: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "control_name"
}

@available(iOS 18.0, *)
struct SetVpnIntent: SetValueIntent {
    static let title: LocalizedStringResource = "control_name"

    @Parameter(title: "control_name")
    var value: Bool

    func perform() async throws -> some IntentResult {
        // Nothing saved yet: the app's Connect sets it up, and the switch stays off.
        guard let m = try await NETunnelProviderManager.loadAllFromPreferences().first else { return .result() }
        var changed = false
        // Another VPN app used since holds the system's slot: ours starts only once it is the enabled one again.
        if value && !m.isEnabled {
            m.isEnabled = true
            changed = true
        }
        // As the app's buttons: Connect brings back the auto-connect rules that Disconnect paused, and
        // Disconnect rests them, or iOS would start the tunnel again.
        if !(m.onDemandRules ?? []).isEmpty && m.isOnDemandEnabled != value {
            m.isOnDemandEnabled = value
            changed = true
        }
        if changed {
            try await m.saveToPreferences()
            try await m.loadFromPreferences()
        }
        if value { try m.connection.startVPNTunnel() } else { m.connection.stopVPNTunnel() }
        return .result()
    }
}
