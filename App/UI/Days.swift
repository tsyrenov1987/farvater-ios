#if ORDEN_CODE
    import SwiftUI

    /// How a day of the calendar went.
    enum DayState: CaseIterable {
        case worked, breaks, silent, given, none

        /// `word`: `DayCredit.word`; the server may know of a day that another phone counted.
        init(_ day: DayLog.Day?, _ word: String?) {
            let quiet = day?.quietMinutes ?? 0
            self =
                if word == DayCredit.given { .given }
                else if quiet >= DayLog.credit || word != nil && word != DayCredit.other { .silent }
                else if quiet > 0 { .breaks }
                else if (day?.on ?? 0) >= 60 { .worked }
                else { .none }
        }

        var name: String {
            switch self {
            case .worked: L("days_worked")
            case .breaks: L("days_breaks")
            case .silent: L("days_silent")
            case .given: L("days_given")
            case .none: L("days_none")
            }
        }
    }

    enum DayCalendar {
        static let span = 30

        /// The last `span` days up to `today` in rows of a week; nil where a row runs out of them. `first`: the weekday
        /// a row starts with, 1 for Sunday, as `Calendar` has it.
        static func weeks(today: Int, first: Int = Calendar.current.firstWeekday) -> [[Int?]] {
            let days = (today - span + 1)...today
            // 1 January 1970, day 0, was a Thursday.
            let start = days.lowerBound - (days.lowerBound + 5 - first + 7) % 7
            return stride(from: start, through: today, by: 7).map { row in (row..<row + 7).map { days.contains($0) ? $0 : nil } }
        }

        /// The days given back in the last week that the person has not seen in the calendar yet.
        static func news(_ credit: DayCredit, seen: String, today: Int = DayLog.today()) -> [Int] {
            (today - 7...today).filter { credit.word($0) == DayCredit.given && DayLog.name($0) > seen }
        }

        private static let whys = ["counted", "traffic", "cap", "paused", "free", "refund", "expired", "forever", "off", DayCredit.other]

        /// Why a silent day was not given back, or not yet: the text's key.
        static func why(_ word: String?) -> String {
            switch word {
            case nil: "days_wait"
            case let word? where whys.contains(word): "days_why_\(word)"
            default: "days_why_date"
            }
        }
    }

    /// The last thirty days one by one: when the VPN worked, when it was silent, and which days were given back.
    struct DaysScreen: View {
        let credit: DayCredit
        /// Has the running tunnel write down the minutes up to now.
        let note: () async -> Void
        /// Asks the server about the days it has said nothing of.
        let refresh: () async -> Void
        @State private var log = DayLog(json: WidgetShared.days)
        @State private var picked: Int?
        @Environment(\.scenePhase) private var scenePhase

        private var today: Int { DayLog.today() }
        /// The day shown below the calendar: the one tapped, or the last one given back, or today.
        private var shown: Int { picked ?? DayCalendar.news(credit, seen: "").last ?? today }

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ScreenHead(L("days_title"), caption: L("days_caption"))
                    VStack(spacing: 0) {
                        // Seven numbers in a row: at the two largest sizes they would run into each other.
                        calendar.dynamicTypeSize(...DynamicTypeSize.accessibility3).padding(.horizontal, 8).padding(.vertical, 10)
                        RowDivider()
                        details(shown).padding(14)
                    }
                    .panel()
                    legend
                    SectionHead(L("days_rule_head"))
                    VStack(alignment: .leading, spacing: 10) {
                        if credit.mode == "count" { Text(L("days_counting")).foregroundStyle(Palette.onSurface) }
                        ForEach(["days_rule", "days_how", "days_limits", "days_privacy"], id: \.self) { Text(L($0)) }
                    }
                    .fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
                }
                .frame(maxWidth: 560)
                .padding(.horizontal, 20).padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                #if DEBUG
                    if DayDemo.on { return log = DayDemo.log }
                #endif
                await note()
                log = DayLog(json: WidgetShared.days)
                await refresh()
            }
        }

        private func state(_ day: Int) -> DayState { DayState(log.days[day], credit.word(day)) }

        private var calendar: some View {
            let weeks = DayCalendar.weeks(today: today)
            return Grid(horizontalSpacing: 2, verticalSpacing: 2) {
                GridRow {
                    ForEach(Fmt.weekdays, id: \.self) {
                        Text($0).fv(.caption).foregroundStyle(Palette.onSurfaceVariant).lineLimit(1).minimumScaleFactor(0.5)
                            .frame(maxWidth: .infinity)
                    }
                }
                .accessibilityHidden(true)
                ForEach(weeks.indices, id: \.self) { w in
                    GridRow {
                        ForEach(0..<7, id: \.self) { i in
                            if let day = weeks[w][i] { cell(day) } else { Color.clear.frame(height: 1) }
                        }
                    }
                }
            }
        }

        private func cell(_ day: Int) -> some View {
            let on = day == shown
            return Button { picked = day } label: {
                VStack(spacing: 4) {
                    Text(Fmt.day(day, "d")).fv(.metric).foregroundStyle(Palette.onSurface).lineLimit(1).minimumScaleFactor(0.5)
                    DayMark(state: state(day))
                }
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(on ? Palette.surfaceContainerHigh : .clear, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                .overlay {
                    if on { RoundedRectangle(cornerRadius: Radius.sm, style: .continuous).strokeBorder(Palette.primary, lineWidth: 1.5) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("\(Fmt.day(day, "dMMMM")), \(state(day).name)"))
            .accessibilityAddTraits(on ? .isSelected : [])
        }

        private func details(_ day: Int) -> some View {
            let d = log.days[day] ?? DayLog.Day()
            let state = state(day)
            let date = Fmt.day(day, "dMMMMEEEE")
            return VStack(alignment: .leading, spacing: 8) {
                Text(day == today ? L("days_today", date) : date).fv(.label).foregroundStyle(Palette.onSurfaceVariant)
                HStack(spacing: 10) {
                    DayMark(state: state).frame(minWidth: 12)
                    Text(state.name).fv(.title).foregroundStyle(Palette.onSurface)
                }
                if d.quietMinutes > 0 { line("days_quiet", d.quietMinutes) }
                if d.on >= 60 { line("days_on", d.on / 60) }
                if d.off >= 60 { line("days_off", d.off / 60) }
                if let text = explanation(state, credit.word(day)) {
                    Text(text).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }

        private func explanation(_ state: DayState, _ word: String?) -> String? {
            switch state {
            case .worked: nil
            case .breaks: L("days_breaks_note")
            case .silent: L(DayCalendar.why(word))
            case .given: L("days_given_note")
            case .none: L("days_none_note")
            }
        }

        private func line(_ key: String, _ minutes: Int) -> some View {
            StackingRow(spacing: 12) {
                Text(L(key)).fv(.bodySmall).foregroundStyle(Palette.onSurfaceVariant).frame(maxWidth: .infinity, alignment: .leading)
                Text(Fmt.minutes(minutes)).fv(.metric).foregroundStyle(Palette.onSurface)
            }
        }

        /// The marks the calendar has, with the number of days under each.
        private var legend: some View {
            let count = DayCalendar.weeks(today: today).joined().compactMap { $0 }.reduce(into: [DayState: Int]()) { $0[state($1), default: 0] += 1 }
            let states = DayState.allCases.filter { count[$0] != nil }
            return VStack(spacing: 6) {
                ForEach(states, id: \.self) { s in
                    HStack(spacing: 10) {
                        DayMark(state: s).frame(minWidth: 24)
                        Text(s.name).fv(.bodySmall).foregroundStyle(Palette.onSurface).frame(maxWidth: .infinity, alignment: .leading)
                        Text(String(count[s] ?? 0)).fv(.metric).foregroundStyle(Palette.onSurfaceVariant)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, 4)
        }
    }

    /// A day's mark: a shape for each state, so that they differ without colour too.
    private struct DayMark: View {
        let state: DayState
        /// The marks grow with the text, all alike, as far as a seventh of the screen's width lets them.
        @ScaledMetric private var text = 1.0

        var body: some View {
            let scale = min(text, 1.6)
            Group {
                switch state {
                case .worked: Marker(ok: true, scale: scale)
                case .breaks:
                    Image(systemName: "circle.lefthalf.filled").resizable().fontWeight(.semibold)
                        .frame(width: 11 * scale, height: 11 * scale).foregroundStyle(Palette.tertiary)
                case .silent: Marker(ok: false, scale: scale)
                case .given:
                    Text(verbatim: "+1").fv(.railTag).foregroundStyle(Palette.onPrimary).padding(.horizontal, 5)
                        .background(Palette.primary, in: Capsule()).barTextSize()
                case .none: Rectangle().fill(Palette.outline).frame(width: 7 * scale, height: 1.5 * scale)
                }
            }
            .frame(height: 14 * scale)
            .accessibilityHidden(true)
        }
    }

    /// The first screen's line about days given back; a tap opens the calendar.
    struct DaysNews: View {
        let days: [Int]
        let action: () -> Void

        var body: some View {
            let dates = days.map { Fmt.day($0, "dMMMM") }.formatted(.list(type: .and).locale(Fmt.uiLocale))
            RowPanel { LinkRow(symbol: "calendar.badge.plus", title: L(days.count > 1 ? "days_news_many" : "days_news", dates), action: action) }
        }
    }

    #if DEBUG
        /// -daysdemo YES: a made-up month, for the simulator, where no tunnel runs to count one.
        enum DayDemo {
            static var on: Bool { UserDefaults.standard.bool(forKey: "daysdemo") }

            static var log: DayLog {
                let today = DayLog.today()
                var days: [String] = []
                for i in 0..<24 where ![5, 11, 12].contains(i) {
                    let quiet = [1: "[840,970]", 8: "[600,632]", 15: "[1100,1225]", 19: "[480,545]"][i] ?? ""
                    days.append("\"\(today - i)\":{\"on\":\(3600 * (3 + i * 7 % 9) + i * 137),\"off\":\(i % 4 == 1 ? 2100 : 0),\"quiet\":[\(quiet)]}")
                }
                return DayLog(json: Data("{\"days\":{\(days.joined(separator: ","))},\"half\":{\"parts\":[],\"tries\":0}}".utf8))
            }

            static var credit: DayCredit {
                var c = DayCredit()
                let today = DayLog.today()
                c.take(.said(mode: "on", days: [DayLog.name(today - 1): DayCredit.given, DayLog.name(today - 15): "traffic"]), asked: [])
                return c
            }
        }
    #endif
#endif
