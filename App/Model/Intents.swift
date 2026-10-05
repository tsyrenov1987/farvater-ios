import AppIntents
import NetworkExtension

/// Farvater Pro's actions for Shortcuts. They drive the VPN configuration the app saved at its last Connect
/// (the catalogue and the auto-connect rules), so one Connect in the app comes first.
struct ConnectIntent: AppIntent {
    static let title: LocalizedStringResource = "intent_connect"
    static let description = IntentDescription("intent_connect_about")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let m = try await Shortcut.manager()
        if [.connecting, .connected, .reasserting].contains(m.connection.status) {
            return .result(dialog: "\(L("intent_already_on"))")
        }
        // As the app's button: Connect brings back the auto-connect rules that Disconnect paused.
        if !(m.onDemandRules ?? []).isEmpty && !m.isOnDemandEnabled {
            m.isOnDemandEnabled = true
            try await m.saveToPreferences()
        }
        try m.connection.startVPNTunnel()
        return .result(dialog: "\(L("intent_connecting"))")
    }
}

struct DisconnectIntent: AppIntent {
    static let title: LocalizedStringResource = "intent_disconnect"
    static let description = IntentDescription("intent_disconnect_about")

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let m = try await Shortcut.manager()
        // As the app's button: auto-connect rests until the next Connect, or iOS would start the tunnel again.
        if m.isOnDemandEnabled {
            m.isOnDemandEnabled = false
            try await m.saveToPreferences()
        }
        m.connection.stopVPNTunnel()
        return .result(dialog: "\(L("intent_disconnected"))")
    }
}

/// "Connected" by the app's rule: only the running extension, having proven delivery, says so; iOS's own
/// status alone never does. The value is true only then.
struct StatusIntent: AppIntent {
    static let title: LocalizedStringResource = "intent_status"
    static let description = IntentDescription("intent_status_about")

    func perform() async throws -> some IntentResult & ReturnsValue<Bool> & ProvidesDialog {
        let m = try await Shortcut.manager()
        guard let session = m.connection as? NETunnelProviderSession,
            [.connecting, .connected, .reasserting].contains(session.status)
        else { return .result(value: false, dialog: "\(L("state_off"))") }
        guard let data = await TunnelController.send(session, TunnelIPC.request(.state)) else {
            return .result(value: false, dialog: "\(L("intent_status_silent"))")
        }
        let o = JSONObject(data: data)
        guard TunnelPhase(rawValue: o.string("phase")) == .on else {
            return .result(value: false, dialog: "\(L("state_proving"))")
        }
        let since = Date(timeIntervalSince1970: Double(o.int("since_ms")) / 1000).formatted(date: .omitted, time: .shortened)
        return .result(value: true, dialog: "\(L("intent_status_on", since))")
    }
}

/// Ready-made in the Shortcuts app and Spotlight, no setup needed.
struct FarvaterShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ConnectIntent(), phrases: ["Connect \(.applicationName)"], shortTitle: "intent_connect", systemImageName: "power")
        AppShortcut(
            intent: DisconnectIntent(), phrases: ["Disconnect \(.applicationName)"], shortTitle: "intent_disconnect",
            systemImageName: "stop.circle")
        AppShortcut(intent: StatusIntent(), phrases: ["\(.applicationName) status"], shortTitle: "intent_status", systemImageName: "checkmark.seal")
    }
}

private enum Shortcut {
    /// The configuration the app saved, for someone who holds Pro.
    static func manager() async throws -> NETunnelProviderManager {
        guard await ProStore.owned() else { throw ShortcutError.needsPro }
        guard let m = try await NETunnelProviderManager.loadAllFromPreferences().first else { throw ShortcutError.notSetUp }
        return m
    }
}

private enum ShortcutError: Error, CustomLocalizedStringResourceConvertible {
    case needsPro, notSetUp

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .needsPro: return "intent_needs_pro"
        case .notSetUp: return "intent_not_set_up"
        }
    }
}
