import Foundation

/// The days the VPN did not work, for the days the subscriber gets back ("Не работал, не платишь"). The extension looks
/// once a minute at what the core heard; from the looks this keeps, for each day, the minutes nothing came through the
/// VPN though the phone was awake and its own network answered. No addresses, no sites. A day is a Moscow day, on any
/// phone: the server extends the term by them.
///
/// Silence is counted in halves of an hour, from the last answer on, not by the clock. A half counts when at least
/// `enough` connections were tried in it and none of them heard a byte. An answer drops the half being watched.
struct DayLog: Codable, Equatable {
    /// Minutes of silence in a day that give it back; the server holds the same number (`CREDIT_MIN`).
    static let credit = 120
    static let keep = 31
    static let half = 1800
    static let enough = 5
    static let every: TimeInterval = 60
    /// Looks further apart than this had the phone asleep between them.
    static let nap: TimeInterval = 150
    /// The core asks the network about every five minutes while nothing comes through.
    static let netFresh: TimeInterval = 420

    /// What the core says at a look: connections tried without an answer since it started, and when a connection
    /// through the paths, and the network past them, last answered.
    struct Look: Equatable {
        var at: Date
        var tries = 0
        var answered: Date?
        var network: Date?
    }

    struct Day: Codable, Equatable {
        /// Seconds the VPN was on with the phone awake: while the phone had a network, and while it had none.
        var on = 0, off = 0
        /// Minutes of the day, `[from, to]`, in order.
        var quiet: [[Int]] = []

        var quietMinutes: Int { quiet.reduce(0) { $0 + $1[1] - $1[0] } }

        fileprivate mutating func add(_ from: Int, _ to: Int) {
            guard to > from else { return }
            if let last = quiet.last, from <= last[1] {
                quiet[quiet.count - 1][1] = max(last[1], to)
            } else {
                quiet.append([from, to])
            }
        }
    }

    /// The half hour being watched: its stretches in seconds since 1970, and what was tried in it. Saved with the days:
    /// a person whose VPN is silent turns it off and on.
    private struct Half: Codable, Equatable {
        var parts: [[Int]] = []
        var tries = 0

        var length: Int { parts.reduce(0) { $0 + $1[1] - $1[0] } }
    }

    /// By the day's number since 1970, in Moscow.
    private(set) var days: [Int: Day] = [:]
    private var half = Half()
    private var last: Look?

    private enum CodingKeys: String, CodingKey { case days, half }

    init() {}

    /// A missing or broken record is an empty one.
    init(json: Data?) {
        self = json.flatMap { try? JSONDecoder().decode(DayLog.self, from: $0) } ?? DayLog()
        if !(half.parts + days.values.flatMap(\.quiet)).allSatisfy({ $0.count == 2 }) { self = DayLog() }
    }

    var json: Data { (try? JSONEncoder().encode(self)) ?? Data("{}".utf8) }

    var watching: Bool { !half.parts.isEmpty }

    mutating func look(_ now: Look) {
        defer { last = now }
        let answered = now.answered.map { $0 > last?.at ?? .distantPast } ?? false
        if answered { half = Half() }
        guard let last else { return }
        let gap = now.at.timeIntervalSince(last.at)
        guard gap > 0, gap <= Self.nap else { return }
        let (from, to) = (Int(last.at.timeIntervalSince1970), Int(now.at.timeIntervalSince1970))
        let day = Self.day(to)
        if days[day] == nil { days = days.filter { $0.key > day - Self.keep } }
        guard answered || now.network.map({ now.at.timeIntervalSince($0) <= Self.netFresh }) ?? false else {
            days[day, default: Day()].off += to - from
            return
        }
        days[day, default: Day()].on += to - from
        if answered { return }
        if let end = half.parts.last?[1], end == from {
            half.parts[half.parts.count - 1][1] = to
        } else {
            half.parts.append([from, to])
        }
        half.tries += max(0, now.tries - last.tries)
        guard half.length >= Self.half else { return }
        if half.tries >= Self.enough { half.parts.forEach { fileQuiet($0[0], $0[1]) } }
        half = Half()
    }

    private mutating func fileQuiet(_ from: Int, _ to: Int) {
        for day in Self.day(from)...Self.day(to) {
            let start = day * 86400 - Self.moscow
            let minute = { (t: Int) in min(1440, max(0, (t - start + 30) / 60)) }
            if from < start + 86400, to > start { days[day, default: Day()].add(minute(from), minute(to)) }
        }
    }

    // MARK: Moscow days

    private static let moscow = 3 * 3600

    static func day(_ seconds: Int) -> Int { Int((Double(seconds + moscow) / 86400).rounded(.down)) }

    static func today(_ now: Date = Date()) -> Int { day(Int(now.timeIntervalSince1970)) }

    /// "2026-12-21", as the server writes a day.
    static func name(_ day: Int) -> String {
        Date(timeIntervalSince1970: Double(day) * 86400).formatted(.iso8601.year().month().day())
    }
}
