#if ORDEN_CODE
    import Foundation
    import Network
    import Observation

    /// The address sites see, before the VPN and through it, asked at Orden's own address: whether the IP changed is
    /// answered in the app, with no other site involved. An address nobody told stays off the screen.
    @MainActor
    @Observable
    final class Addresses {
        struct Seen: Equatable {
            let ip: String
            /// The country of the address, a two-letter code; "" when unknown.
            let country: String
        }

        /// The phone's own address, as it was before the VPN came up. On another network it was another.
        var own: Seen? { ownPlace.map { Self.same($0, network) } == true ? ownFound : nil }
        private var ownFound: Seen?
        /// The network `ownFound` was told on.
        private var ownPlace: String?
        /// The address sites see while the VPN is on.
        private(set) var seen: Seen?
        /// The network the phone is on (`NetworkKey`): on another one the phone's own address is another.
        private(set) var network = ""

        nonisolated static let source = "https://api.ordenclub.org/cdn-cgi/trace"

        /// Asks for the address that goes with the tunnel's state now: the phone's own while it is off, the server's
        /// once it is on. In between there is nothing sure to say.
        func refresh(on: Bool, off: Bool) async {
            guard on || off else { return }
            if off { seen = nil }
            let place = network
            // The first connection through a tunnel that just came up may be lost with the old route.
            for pause in [0, 2, 5] {
                if pause > 0 { try? await Task.sleep(for: .seconds(pause)) }
                if Task.isCancelled { return }
                let found = await Self.ask()
                if Task.isCancelled { return }
                guard let found else {
                    // The one shown may be of another network or server: no address is better than an old one.
                    if on { seen = nil } else { ownFound = nil }
                    continue
                }
                if on { seen = found } else { (ownFound, ownPlace) = (found, place) }
                return
            }
        }

        /// The same Wi-Fi may be told without its gateways, and then with them.
        nonisolated static func same(_ a: String, _ b: String) -> Bool {
            a == b || (a == "wifi" && b.hasPrefix("wifi:")) || (b == "wifi" && a.hasPrefix("wifi:"))
        }

        func watch() async {
            let monitor = NWPathMonitor()
            defer { monitor.cancel() }
            for await path in monitor.pathUpdates(on: .global(qos: .utility)) { network = path.networkKey ?? "" }
        }

        nonisolated private static func ask() async -> Seen? {
            guard let url = URL(string: source) else { return nil }
            // A connection of its own each time: one kept from before the tunnel would tell the old address.
            let session = URLSession(configuration: .ephemeral)
            defer { session.finishTasksAndInvalidate() }
            let ask = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
            guard let (body, response) = try? await session.data(for: ask), (response as? HTTPURLResponse)?.statusCode == 200
            else { return nil }
            return read(String(decoding: body, as: UTF8.self))
        }

        /// `ip=` and `loc=` out of the answer's lines.
        nonisolated static func read(_ text: String) -> Seen? {
            var fields: [Substring: Substring] = [:]
            for line in text.split(separator: "\n") {
                let kv = line.split(separator: "=", maxSplits: 1)
                if kv.count == 2 { fields[kv[0]] = kv[1] }
            }
            guard let ip = fields["ip"], !ip.isEmpty, ip.count <= 45, ip.allSatisfy({ $0.isHexDigit || $0 == "." || $0 == ":" }) else { return nil }
            let country = fields["loc"].map(String.init) ?? ""
            return Seen(ip: String(ip), country: country.count == 2 && country != "XX" ? country : "")
        }
    }
#endif
