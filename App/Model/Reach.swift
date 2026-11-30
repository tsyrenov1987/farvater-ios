import Foundation

/// "Does this site answer through the VPN": one small page per site the person adds, asked by the app while the tunnel
/// carries the phone's traffic. An answer says the site is reachable from the exit; it says nothing about signing in.
enum Reach {
    /// `accepted`: codes besides 2xx that mean the service answered as it should (an API asking for a key).
    struct Service: Identifiable, Equatable {
        let id: String
        let name: String
        let url: String
        var accepted: Set<Int> = []
    }

    enum Verdict: Equatable {
        /// The service answered as expected.
        case answers
        /// The service answered, and refused this exit: 403 or 451.
        case refused
        /// Some other HTTP answer.
        case code
        /// Nothing came back: a timeout, a reset, a name that does not resolve.
        case silent
    }

    struct Result: Equatable {
        let verdict: Verdict
        let code: Int
        let ms: Int64
    }

    /// One answer is waited for this long; the slowest service decides how long the whole list takes.
    static let timeout: TimeInterval = 10

    /// The sites the person asked about, kept between launches.
    static var saved: [String] {
        get { UserDefaults.standard.stringArray(forKey: "reach.sites") ?? [] }
        set { UserDefaults.standard.set(Array(newValue.suffix(12)), forKey: "reach.sites") }
    }

    static func service(_ url: String) -> Service { Service(id: url, name: URLComponents(string: url)?.host ?? url, url: url) }

    /// `code`: the HTTP status, 0 when nothing came back.
    static func judge(accepted: Set<Int>, code: Int) -> Verdict {
        if (200..<300).contains(code) || accepted.contains(code) { return .answers }
        if code == 403 || code == 451 { return .refused }
        return code == 0 ? .silent : .code
    }

    /// What the user typed, as the https address to ask; nil when it is not a site's address.
    static func address(_ input: String) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty || text.contains(where: \.isWhitespace) { return nil }
        let lower = text.lowercased()
        let url: String
        if lower.hasPrefix("https://") {
            url = text
        } else if lower.hasPrefix("http://") {
            url = "https://" + text.dropFirst(7)
        } else if text.contains("://") {
            return nil
        } else {
            url = "https://" + text
        }
        guard let host = URLComponents(string: url)?.host, host.contains("."), !host.hasPrefix("."), !host.hasSuffix(".") else { return nil }
        return url
    }

    /// Asks for the page and stops at its headers: the answer's code is all that is read.
    static func ask(_ s: Service, session: URLSession) async -> Result {
        guard let url = URL(string: s.url) else { return Result(verdict: .silent, code: 0, ms: 0) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: timeout)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let start = Date()
        var code = 0
        if let (bytes, response) = try? await session.bytes(for: request) {
            code = (response as? HTTPURLResponse)?.statusCode ?? 0
            bytes.task.cancel()
        }
        return Result(verdict: judge(accepted: s.accepted, code: code), code: code, ms: Int64(Date().timeIntervalSince(start) * 1000))
    }
}
