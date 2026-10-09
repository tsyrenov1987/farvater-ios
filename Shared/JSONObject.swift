import Foundation

/// A lenient view of a JSON object as the core writes it: Go leaves out empty fields, so a missing
/// field reads as its default, the way the Android app reads it with `optString`/`optLong`.
struct JSONObject {
    let raw: [String: Any]

    init(_ raw: [String: Any] = [:]) { self.raw = raw }

    init(json: String) { self.init(data: Data(json.utf8)) }

    init(data: Data) {
        raw = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    /// Back to JSON text; nil for an empty object.
    var json: String? {
        guard !raw.isEmpty, let data = try? JSONSerialization.data(withJSONObject: raw, options: .sortedKeys) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func has(_ key: String) -> Bool { raw[key] != nil }
    func string(_ key: String) -> String { raw[key] as? String ?? "" }
    func bool(_ key: String) -> Bool { (raw[key] as? NSNumber)?.boolValue ?? false }
    func int(_ key: String, _ fallback: Int64 = 0) -> Int64 { (raw[key] as? NSNumber)?.int64Value ?? fallback }
    func double(_ key: String) -> Double { (raw[key] as? NSNumber)?.doubleValue ?? 0 }
    func object(_ key: String) -> JSONObject? { (raw[key] as? [String: Any]).map(JSONObject.init) }
    func objects(_ key: String) -> [JSONObject] { (raw[key] as? [[String: Any]] ?? []).map(JSONObject.init) }

    /// Parses a JSON array of objects (the core's ReceiptsJSON).
    static func array(json: String) -> [JSONObject] {
        ((try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [[String: Any]] ?? []).map(JSONObject.init)
    }
}
