import Foundation

/// A localized string from the catalogue; with arguments, a format (plural forms come from the catalogue).
func L(_ key: String) -> String { NSLocalizedString(key, comment: "") }

func L(_ key: String, _ args: CVarArg...) -> String {
    String(format: NSLocalizedString(key, comment: ""), locale: Locale.current, arguments: args)
}

/// The design code's numbers: one decimal below ten, none from ten up, a trailing zero dropped, the locale's separator.
enum Fmt {
    /// Numbers follow the app's language (a Russian screen writes 1,4 even with a US region), as on Android.
    static var uiLocale: Locale { Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en") }

    static func num(_ v: Double, decimals: Int, locale: Locale = uiLocale) -> String {
        let f = NumberFormatter()
        f.locale = locale
        f.numberStyle = .decimal
        f.minimumFractionDigits = 0
        f.maximumFractionDigits = decimals
        f.usesGroupingSeparator = false
        return f.string(from: NSNumber(value: v)) ?? String(v)
    }

    private static func scaled(_ v: Double) -> String { num(v, decimals: v < 10 ? 1 : 0) }

    /// Bytes by steps of 1024, as Orden counts a plan's gigabytes, written the way people write them: KB, MB, GB.
    static func bytes(_ n: Int64) -> String {
        if n < 1024 { return L("unit_b", String(n)) }
        if n < 1024 * 1024 { return L("unit_kib", scaled(Double(n) / 1024)) }
        if n < 1024 * 1024 * 1024 { return L("unit_mib", scaled(Double(n) / (1024 * 1024))) }
        return L("unit_gib", scaled(Double(n) / (1024 * 1024 * 1024)))
    }

    static func millis(_ ms: Int64) -> String {
        ms < 1000 ? L("unit_ms", String(ms)) : L("unit_s", num(Double(ms) / 1000, decimals: 1))
    }

    /// Clock time in the phone's 12/24-hour setting.
    static func clock(_ ms: Int64) -> String {
        Date(timeIntervalSince1970: TimeInterval(ms) / 1000).formatted(date: .omitted, time: .shortened)
    }

    /// "22 Nov" and the like for a day counted from 1970, whatever the zone it was counted in.
    static func day(_ day: Int, _ template: String = "dMMM") -> String {
        let f = DateFormatter()
        f.locale = uiLocale
        f.timeZone = TimeZone(identifier: "UTC")
        f.setLocalizedDateFormatFromTemplate(template)
        return f.string(from: Date(timeIntervalSince1970: TimeInterval(day) * 86400))
    }

    /// "15 January", with the year only when it is far enough off to be in doubt: the day a moment falls on where the
    /// phone is.
    static func date(_ seconds: Int64, now: Int64 = Int64(Date().timeIntervalSince1970)) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(seconds))
        let f = DateFormatter()
        f.locale = uiLocale
        f.setLocalizedDateFormatFromTemplate(abs(seconds - now) > 300 * 86_400 ? "dMMMMy" : "dMMMM")
        return f.string(from: date)
    }

    /// "Mon", "Tue"…, from the day the phone's weeks start with.
    static var weekdays: [String] {
        var c = Calendar(identifier: .gregorian)
        c.locale = uiLocale
        let first = Calendar.current.firstWeekday - 1
        return (0..<7).map { c.shortStandaloneWeekdaySymbols[(first + $0) % 7] }
    }

    /// "2 h 10 min"
    static func minutes(_ n: Int) -> String {
        Duration.seconds(n * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated).locale(uiLocale))
    }

    /// "Delivered 256 KB in 0.9 s via Hysteria 2"
    static func proofLine(_ p: Proof) -> String { L("proof_line", bytes(p.bytes), millis(p.ms), railNames[p.rail] ?? p.rail) }
}
