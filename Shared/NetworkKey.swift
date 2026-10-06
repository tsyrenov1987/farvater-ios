import CryptoKit
import Foundation

/// The core's key for the network the phone is on (farvater-core DESIGN §9): the core keeps what it learned per
/// network and resumes it when the phone comes back. A Wi-Fi is told apart by its gateways, hashed, so neither
/// its name nor its addresses go further than this; mobile and wired are one network each.
enum NetworkKey {
    /// nil: no usable network. A Wi-Fi whose gateways are not known yet is plain "wifi".
    static func of(wifi: Bool, cellular: Bool, wired: Bool, gateways: [String]) -> String? {
        if wifi {
            guard !gateways.isEmpty else { return "wifi" }
            let digest = SHA256.hash(data: Data(gateways.sorted().joined(separator: ",").utf8))
            return "wifi:" + digest.prefix(4).map { String(format: "%02x", $0) }.joined()
        }
        if cellular { return "cell" }
        if wired { return "wired" }
        return nil
    }

    /// The key to tell the core when the phone reports `next` after `last`: nil when nothing changed. A Wi-Fi
    /// seen for a moment without its gateways is taken for the one the phone is on.
    static func change(from last: String, to next: String?) -> String? {
        guard let next, next != last, !(next == "wifi" && last.hasPrefix("wifi:")) else { return nil }
        return next
    }
}
