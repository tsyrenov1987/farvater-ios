import Foundation

/// Bytes the tunnel carried, by day (days since 1970, the phone's zone), the last `keep` days. Kept on the phone only.
struct TrafficLog: Equatable {
    static let keep: Int64 = 30

    struct Day: Equatable {
        let day: Int64
        let up: Int64
        let down: Int64
    }

    private var days: [Int64: [Int64]] = [:]

    /// A missing or broken record is an empty one: the count starts again rather than fail.
    init(json: Data?) {
        guard let json, let o = (try? JSONSerialization.jsonObject(with: json)) as? [String: [NSNumber]] else { return }
        for (k, v) in o {
            guard let day = Int64(k), v.count == 2 else {
                days = [:]
                return
            }
            days[day] = v.map(\.int64Value)
        }
    }

    mutating func add(day: Int64, up: Int64, down: Int64) {
        let d = days[day] ?? [0, 0]
        days[day] = [d[0] + up, d[1] + down]
        days = days.filter { $0.key > day - Self.keep }
    }

    /// The `n` days ending with `today`, oldest first; a day with no record is a day of zeros.
    func last(_ n: Int, today: Int64) -> [Day] {
        (today - Int64(n) + 1...today).map { Day(day: $0, up: days[$0]?[0] ?? 0, down: days[$0]?[1] ?? 0) }
    }

    var json: Data {
        (try? JSONSerialization.data(withJSONObject: Dictionary(uniqueKeysWithValues: days.map { (String($0.key), $0.value) }))) ?? Data("{}".utf8)
    }

    static func today(_ now: Date = Date(), zone: TimeZone = .current) -> Int64 {
        Int64(((now.timeIntervalSince1970 + Double(zone.secondsFromGMT(for: now))) / 86400).rounded(.down))
    }
}

/// Turns the core's running totals for a session into what was carried since the last look.
struct TrafficMeter {
    private var up: Int64 = 0
    private var down: Int64 = 0

    /// Totals below the last ones are a core that started over: all of them are new.
    mutating func since(up upTotal: Int64, down downTotal: Int64) -> (up: Int64, down: Int64) {
        let fresh = upTotal < up || downTotal < down
        let d = fresh ? (upTotal, downTotal) : (upTotal - up, downTotal - down)
        up = upTotal
        down = downTotal
        return d
    }
}
