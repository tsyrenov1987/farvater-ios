import Foundation

/// Addresses of the tunnel interface and the matching hev-socks5-tunnel config.
enum HevConfig {
    static let mtu = 8500
    static let tunV4 = "198.18.0.1"
    static let tunV6 = "fc00::1"

    /// Mapped DNS: A queries are answered from 100.64.0.0/10 and the name is remembered, so the switchboard
    /// gets CONNECT by name and names resolve at the exit. AAAA gets no answers, so apps use IPv4. UDP reaches
    /// the switchboard inside TCP (`udp: 'tcp'`, one loopback connection per app socket); it refuses UDP/443
    /// (QUIC) at once, so apps fall back to TCP.
    static let dns = "198.18.0.2"

    /// `user`/`pass`: the switchboard's per-session credentials; other apps can reach its port.
    /// `misc` follows hev's advice for iOS, where the whole extension lives in about 50 MiB: small TCP
    /// buffers and task stacks, and a cap on sessions.
    static func yaml(socksPort: Int, user: String, pass: String) -> String {
        """
        tunnel:
          mtu: \(mtu)
          ipv4: \(tunV4)
          ipv6: '\(tunV6)'
        socks5:
          port: \(socksPort)
          address: 127.0.0.1
          username: '\(user)'
          password: '\(pass)'
          udp: 'tcp'
        mapdns:
          address: \(dns)
          port: 53
          network: 100.64.0.0
          netmask: 255.192.0.0
          cache-size: 10000
        misc:
          task-stack-size: 24576
          tcp-buffer-size: 4096
          max-session-count: 1200
          log-level: warn

        """
    }
}

extension String {
    var isURL: Bool {
        let s = lowercased()
        return s.hasPrefix("https://") || s.hasPrefix("http://")
    }
}
