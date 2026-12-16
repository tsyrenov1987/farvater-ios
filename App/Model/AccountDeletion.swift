import Foundation

/// Deleting the account the app made (App Store guideline 5.1.1(v)): Orden's server erases an account opened by an App
/// Store purchase at once. A code issued by Orden's bot or site may be shared with family, so the server leaves it to
/// support. An App Store subscription is the person's to cancel in the App Store; deleting the account does not stop it.
enum AccountDeletion {
    /// The same doors as the purchase's: Orden's two plain ones, then the server's own name.
    nonisolated static let urls = [
        OrdenMirror.plainDoor + "/account/delete", OrdenMirror.spareDoor + "/account/delete", "https://api.ordenclub.org/account/delete",
    ]

    enum Outcome: Equatable {
        /// Erased, or the server no longer knows the code.
        case deleted
        /// The code was issued outside the app: support deletes it.
        case notFromApp
        /// No door answered.
        case failed
    }

    nonisolated static func request(code: String) async -> Outcome {
        let body = Data(#"{"confirm":"DELETE","via":"ios"}"#.utf8)
        for address in urls {
            guard let url = URL(string: address) else { continue }
            var ask = URLRequest(url: url, timeoutInterval: 15)
            ask.httpMethod = "POST"
            ask.setValue("Bearer " + code, forHTTPHeaderField: "Authorization")
            ask.setValue("application/json", forHTTPHeaderField: "Content-Type")
            ask.httpBody = body
            guard let (reply, response) = try? await URLSession.shared.data(for: ask),
                let status = (response as? HTTPURLResponse)?.statusCode
            else { continue }
            if let outcome = outcome(status: status, body: reply) { return outcome }
        }
        return .failed
    }

    /// `{"ok":true}` with 200; 404 with `{"error":"invalid code"}` from the server itself (a door that does not know
    /// the path answers 404 too, without that body); 403 `{"error":"not_app"}`. nil: try the next door.
    nonisolated static func outcome(status: Int, body: Data) -> Outcome? {
        let o = JSONObject(data: body)
        if status == 200 && o.bool("ok") { return .deleted }
        if status == 404 && o.string("error") == "invalid code" { return .deleted }
        if status == 403 && o.string("error") == "not_app" { return .notFromApp }
        return nil
    }
}
