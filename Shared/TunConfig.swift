import Foundation

/// Addresses of the tunnel interface. Names the engine stands in for get addresses from 198.18.1.0 on (`Names`),
/// clear of these two.
enum TunConfig {
    static let mtu = 8500
    static let tunV4 = "198.18.0.1"
    static let tunV6 = "fc00::1"
    /// Lookups sent here are answered by the engine (any address on port 53 is), so flows go out by name and
    /// names resolve at the exit.
    static let dns = "198.18.0.2"
}

extension String {
    var isURL: Bool {
        let s = lowercased()
        return s.hasPrefix("https://") || s.hasPrefix("http://")
    }
}
