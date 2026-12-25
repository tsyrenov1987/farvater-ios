import Foundation

/// How a flow ended, as its receipt row says it: the breaker's verdict, worded.
enum Ending { case delivered, closed, reset, handshake, silence, stall, timeout }

extension Receipt {
    var ending: Ending {
        switch sig {
        case "": return firstByteMs >= 0 ? .delivered : .closed
        case "reset": return .reset
        case "handshake": return .handshake
        case "blackhole": return .silence
        default: return end == "timeout" ? .timeout : .stall  // throttle: shaped after the first byte
        }
    }
}

extension PathState {
    /// The share of the path's receipts the breaker counts as served, among those with a verdict; nil before any.
    var servedShare: Double? { served + blocked > 0 ? Double(served) / Double(served + blocked) : nil }

    /// The catalogue's label for the path, or nil when it only gave the address (the screen then says "Path N").
    var label: String? { id == server || id.hasPrefix("\(server)#") ? nil : id }
}

/// A path's standing, as its chip says it. Bypassing is always temporary.
enum Mood { case leading, reserve, scouting, benched }

extension CoreStatus {
    /// Scouting: the brain sent an exploration flow down the path within the last minute.
    func mood(_ p: PathState, nowMs: Int64) -> Mood {
        if p.leader { return .leading }
        if !p.tripped.isEmpty { return .benched }
        if recent.contains(where: { $0.path == p.id && $0.explore && nowMs - $0.atMs < 60_000 }) { return .scouting }
        return .reserve
    }

    func railOf(_ path: String) -> String { paths.first { $0.id == path }?.rail ?? "" }

    /// Leader first, then paths with receipts by delivery, then the untried in catalogue order.
    var ranked: [PathState] {
        paths.enumerated().sorted { a, b in
            let (x, y) = (a.element, b.element)
            if x.leader != y.leader { return x.leader }
            if (x.receipts > 0) != (y.receipts > 0) { return x.receipts > 0 }
            if x.delivMean != y.delivMean { return x.delivMean > y.delivMean }
            return a.offset < b.offset
        }.map(\.element)
    }
}

/// Transport names as the design code writes them.
let railNames = [
    "reality": "Reality", "hy2": "Hysteria 2", "xhttp": "XHTTP", "ws": "WebSocket", "grpc": "gRPC", "tls": "TLS", "kilvater": "Kilvater", "kilbond": "Kilbond", "ss": "Shadowsocks",
]

/// Kinds of catalogue failure the screens explain in plain words.
enum CatalogueProblem: Equatable {
    case http(Int), host, timeout, tls, noPaths, path, format, connect

    /// Classifies the core's error text: the Swift engine's (`Core.describe`: an `EngineError` as Swift prints it,
    /// `transport("…")` wrapping Network.framework's own words) and the Go core's of the older builds; nil when it is
    /// none of the known kinds. Case is ignored: Network.framework says "Connection reset by peer", Go "connection".
    /// Support 12.12 (ORDEN-E7KQ8, iPhone 2.0): every mirror cut, and the last one's reset matched nothing, so the
    /// sheet said only "the catalogue failed the check".
    init?(error: String) {
        if error.isEmpty { return nil }
        let e = error.lowercased()
        func any(_ words: String...) -> Bool { words.contains { e.contains($0) } }
        if let m = error.firstMatch(of: /HTTP (\d{3})/), let code = Int(m.1) {
            self = .http(code)
        } else if any("no such host", "nosuchrecord", "nxdomain") {
            self = .host
        } else if e == "timeout" || any("timeout", "timed out", "deadline exceeded") {
            self = .timeout
        } else if any("x509", "tls:", "tls(", "alert(", "untrusted(", "certificate") {
            self = .tls
        } else if any("no supported paths", "no path this client knows", "catalogue: no paths") {
            self = .noPaths
        } else if error.hasPrefix("path ") {
            self = .path
        } else if any("neither json", "empty catalogue", "catalogue json", "json of an unknown shape") || error == "base64" {
            self = .format
        } else if e == "closed" || e == "short"
            || any("dial tcp", "connection", "eof", "unreachable", "network is down", "no route", "web: no answer",
                   "not an http answer", "broken chunk")
        {
            self = .connect
        } else {
            return nil
        }
    }

    /// The catalogue was not read at all, so nothing is said about the code: changing it would not help.
    var unread: Bool {
        switch self {
        case .host, .timeout, .connect: true
        default: false
        }
    }

    /// Why the catalogue didn't load or check, in plain words. The raw text is never shown: it can carry
    /// the catalogue link itself, and screenshots travel.
    var reason: String {
        switch self {
        case .http(let code): return L("reason_http", code)
        case .host: return L("reason_host")
        case .timeout: return L("reason_timeout")
        case .tls: return L("reason_tls")
        case .noPaths: return L("reason_no_paths")
        case .path: return L("reason_path")
        case .format: return L("reason_format")
        case .connect: return L("reason_connect")
        }
    }
}
