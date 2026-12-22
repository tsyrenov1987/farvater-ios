#if ORDEN_CODE
import CryptoKit
import Foundation

/// Orden's signed list of doors, the one its own apps read (F-122, 14.11.2026): a TXT record at `name` holding
/// base64url("v1|<https origins, comma-separated>|<unix time>") + "." + base64url(ECDSA P-256 SHA-256 signature, DER),
/// made offline with the key whose public half is `key`. When every door and mirror built in is cut, the doors signed
/// since still reach the catalogue without a new build. A resolver cannot hand out its own doors: only the offline key
/// makes a list that verifies. The core reads the same list on the desktop (service/signeddoors.go), the Android app
/// in SignedDoors.kt. In Shared: the app imports with it, the tunnel refreshes with it.
enum SignedDoors {
    /// This app's own record, signed with the same key: Orden's own names and one of its own addresses, nothing else.
    static let name = "_ob-ios.orden.club"
    static let key =
        "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAECMbnAhTLN0sl5awYjapdXxKLrrQt7tIjrPYsD0tLVf7C5d04yOkjk4QScWuohxGbahAPbtV2dDj/Oey+rBHZAg=="
    /// A list older than this is not taken (it is re-signed well within it), nor one from more than a day ahead.
    private static let maxAge: Int64 = 90 * 24 * 3600
    private static let ahead: Int64 = 24 * 3600
    /// Asked by address and over HTTPS, so reading the list depends neither on the system's resolver nor on Orden's names.
    private static let resolvers = ["https://1.1.1.1/dns-query", "https://8.8.8.8/resolve"]

    /// The origins of Orden's signed list, or none when no resolver gives a list that verifies. Blocking: off the main thread.
    static func fetch() -> [String] {
        guard let der = Data(base64Encoded: key), let pub = try? P256.Signing.PublicKey(derRepresentation: der) else { return [] }
        let now = Int64(Date().timeIntervalSince1970)
        for r in resolvers {
            let doors = verify(joined(txt(r)), key: pub, now: now)
            if !doors.isEmpty { return doors }
        }
        return []
    }

    /// The DNS JSON reply for the TXT record `name` from the resolver at `endpoint`; empty when none came.
    private static func txt(_ endpoint: String) -> Data {
        guard let url = URL(string: endpoint + "?name=" + name + "&type=TXT") else { return Data() }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        req.setValue("application/dns-json", forHTTPHeaderField: "Accept")
        final class Box: @unchecked Sendable { var data = Data() }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        let task = URLSession.shared.dataTask(with: req) { data, response, _ in
            if (response as? HTTPURLResponse)?.statusCode == 200, let data, data.count <= 64 << 10 { box.data = data }
            done.signal()
        }
        task.resume()
        if done.wait(timeout: .now() + 10) == .timedOut { task.cancel(); return Data() }
        return box.data
    }

    /// The TXT answers of a DNS JSON reply, joined: a long record comes split into quoted strings, "a" "b".
    static func joined(_ json: Data) -> String {
        guard let o = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let answers = o["Answer"] as? [[String: Any]] else { return "" }
        return answers.filter { ($0["type"] as? Int) == 16 }
            .map { (($0["data"] as? String) ?? "").replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: " ", with: "") }
            .joined()
    }

    /// The origins in `blob` when `key` signed it and it is fresh at `now` (unix seconds); none otherwise.
    static func verify(_ blob: String, key: P256.Signing.PublicKey, now: Int64) -> [String] {
        let halves = blob.split(separator: ".", omittingEmptySubsequences: false)
        guard halves.count == 2, let payload = base64url(halves[0]), let sigDER = base64url(halves[1]),
              let sig = try? P256.Signing.ECDSASignature(derRepresentation: sigDER),
              key.isValidSignature(sig, for: payload) else { return [] }
        let parts = String(decoding: payload, as: UTF8.self).split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "v1", let at = Int64(parts[2]), at >= now - maxAge, at <= now + ahead else { return [] }
        var seen = Set<String>()
        return parts[1].split(separator: ",").compactMap { raw in
            var o = raw.trimmingCharacters(in: .whitespaces)
            while o.hasSuffix("/") { o.removeLast() }
            guard o.count <= 200, let c = URLComponents(string: o), c.scheme == "https", let host = c.host, !host.isEmpty,
                  c.user == nil, c.password == nil, c.path.isEmpty, c.query == nil, c.fragment == nil else { return nil }
            let authority = c.port.map { "\(host):\($0)" } ?? host
            return seen.insert(authority.lowercased()).inserted ? "https://" + authority : nil
        }
    }

    /// base64url with or without its padding.
    private static func base64url(_ s: Substring) -> Data? {
        var b = s.replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        if b.isEmpty { return nil }
        b += String(repeating: "=", count: (4 - b.count % 4) % 4)
        return Data(base64Encoded: b)
    }
}
#endif
