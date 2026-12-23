#if ORDEN_CODE
import Engine
import Foundation
import Testing

@testable import Farvater

/// 21.12.2026 in Moscow, `minute` minutes in.
private func msk(_ minute: Double, day: Int = 20808) -> Date { Date(timeIntervalSince1970: Double(day) * 86400 - 3 * 3600 + minute * 60) }

/// The core as the extension sees it once a minute.
private struct Phone {
    var log = DayLog()
    var core = DayLog.Look(at: .distantPast)

    /// Looks from `from` to `to` minutes of the day; what the core heard meanwhile is up to `each`.
    mutating func run(_ from: Double, _ to: Double, day: Int = 20808, _ each: (inout DayLog.Look) -> Void) {
        for m in stride(from: from, through: to, by: 1) {
            core.at = msk(m, day: day)
            each(&core)
            log.look(core)
        }
    }

    mutating func silent(_ from: Double, _ to: Double, day: Int = 20808) {
        run(from, to, day: day) {
            $0.network = $0.at
            $0.tries += 1
        }
    }

    mutating func works(_ from: Double, _ to: Double) {
        run(from, to) {
            $0.network = $0.at
            $0.answered = $0.at
        }
    }

    func day(_ day: Int = 20808) -> DayLog.Day { log.days[day] ?? DayLog.Day() }
}

struct DayLogTests {
    @Test func twoHoursOfSilenceAreADay() {
        var p = Phone()
        p.works(600, 610)
        p.silent(611, 730)
        // From the look that heard the last answer, not from the next half hour of the clock.
        #expect(p.day().quiet == [[610, 730]])
        #expect(p.day().quietMinutes == DayLog.credit)
        #expect(p.day().on == 130 * 60)
        #expect(p.day().off == 0)
    }

    @Test func anAnswerDropsTheHalfHourBeingWatched() {
        var p = Phone()
        p.silent(600, 629)
        p.works(630, 630)
        p.silent(631, 659)
        #expect(p.day().quiet.isEmpty)
        #expect(p.log.watching)
        p.works(660, 660)
        #expect(!p.log.watching)
        // The halves that ended stay.
        p.silent(661, 695)
        p.works(696, 700)
        #expect(p.day().quiet == [[660, 690]])
    }

    @Test func anAnswerBetweenTwoLooksCounts() {
        var p = Phone()
        p.silent(600, 628)
        p.core.answered = msk(628.5)
        p.silent(629, 658)
        #expect(p.day().quiet.isEmpty)
        p.silent(659, 659)
        #expect(p.day().quiet == [[629, 659]])
    }

    @Test func aPhoneNobodyUsesIsNotSilent() {
        var p = Phone()
        p.run(600, 800) {
            $0.network = $0.at
            if $0.at.timeIntervalSince(msk(600)).truncatingRemainder(dividingBy: 600) == 0 { $0.tries += 1 }
        }
        #expect(p.day().quiet.isEmpty)
        #expect(p.day().on == 200 * 60)
    }

    @Test func sleepIsNotCountedAndDoesNotEndTheSilence() {
        var p = Phone()
        p.silent(600, 620)
        // An hour asleep, then ten minutes more.
        p.silent(680, 690)
        #expect(p.day().quiet == [[600, 620], [680, 690]])
        #expect(p.day().on == 30 * 60)
    }

    @Test func aPhoneWithoutANetworkIsNotOurSilence() {
        var p = Phone()
        p.silent(600, 610)
        p.run(611, 700) { $0.tries += 1 }
        // Its network last answered at 610: seven minutes more could still be the VPN's.
        #expect(p.day().quiet.isEmpty)
        #expect(p.day().off == 83 * 60)
        p.silent(701, 714)
        #expect(p.day().quiet == [[600, 617], [700, 713]])
    }

    @Test func theSilenceOutlivesARestart() {
        var p = Phone()
        p.silent(600, 620)
        // Off and on: the core starts over, the record is read back.
        p = Phone(log: DayLog(json: p.log.json))
        #expect(p.log.watching)
        p.silent(625, 635)
        #expect(p.day().quiet == [[600, 620], [625, 635]])
        // A core that already heard something when first looked at ends it too.
        p.silent(636, 640)
        p = Phone(log: DayLog(json: p.log.json))
        p.works(650, 650)
        #expect(!p.log.watching)
    }

    @Test func midnightInMoscowDividesTheSilence() {
        var p = Phone()
        p.silent(1410, 1530)
        #expect(p.day().quiet == [[1410, 1440]])
        #expect(p.day(20809).quiet == [[0, 90]])
        #expect(DayLog.name(20808) == "2026-12-21")
        #expect(DayLog.today(msk(0)) == 20808)
        #expect(DayLog.today(msk(-0.1)) == 20807)
    }

    @Test func aMonthIsKept() {
        var p = Phone()
        p.silent(600, 640)
        for d in 1...31 { p.silent(600, 640, day: 20808 + d) }
        #expect(p.log.days.count == 31)
        #expect(p.log.days[20808] == nil)
        #expect(DayLog(json: Data("nonsense".utf8)) == DayLog())
        #expect(DayLog(json: Data(#"{"days":["1",{"on":1,"off":1,"quiet":[[1]]}],"half":{"parts":[],"tries":0}}"#.utf8)) == DayLog())
    }

    /// What the core counts as asked in vain.
    @Test func whichReceiptsAreUnheard() {
        var r = Engine.Receipt(path: "a")
        (r.end, r.lasted) = (.timeout, 10)
        #expect(r.unheard)
        r.waived = "netdown"
        #expect(r.unheard)
        for why in ["sleep", "netchange", "dst"] {
            r.waived = why
            #expect(!r.unheard)
        }
        r.waived = ""
        r.end = .refused
        #expect(!r.unheard)
        (r.end, r.lasted) = (.local, 0.4)
        #expect(!r.unheard)
        r.lasted = 5
        #expect(r.unheard)
        // Open and unused: the app was waiting for nothing.
        r.ready = 0.1
        #expect(!r.unheard)
        r.asked = true
        #expect(r.unheard)
        r.answer = 0.2
        #expect(!r.unheard)
    }
}

struct DayCreditTests {
    private func log(_ minutes: Int, day: Int = 20808) -> DayLog {
        var p = Phone()
        p.silent(600, 600 + Double(minutes), day: day)
        return p.log
    }

    @Test func aDayIsSentOnceItHasTwoHours() throws {
        let c = DayCredit()
        #expect(c.due(log(119), now: msk(800)).isEmpty)
        let due = c.due(log(120), now: msk(800))
        #expect(due.count == 1)
        #expect(due.first?["d"] as? String == "2026-12-21")
        #expect(due.first?["quiet"] as? [[Int]] == [[600, 720]])
        // Nothing but the date and the minutes leaves the phone.
        #expect(due.first?.count == 2)
    }

    @Test func theServersWordIsFinalButForTraffic() {
        var c = DayCredit()
        let asked = c.due(log(120), now: msk(800))
        c.take(.said(mode: "on", days: ["2026-12-21": "traffic", "2026-12-02": "credited"]), asked: asked, now: msk(800))
        #expect(c.days == ["2026-12-21": "traffic", "2026-12-02": "credited"])
        #expect(c.due(log(120), now: msk(900)).isEmpty)
        #expect(c.due(log(150), now: msk(900)).count == 1)
        #expect(c.due(log(150), now: msk(900, day: 20815)).isEmpty)
        c.take(.said(mode: "on", days: ["2026-12-21": "credited"]), asked: asked, now: msk(900))
        #expect(c.due(log(180), now: msk(1000)).isEmpty)
        #expect(DayCredit(json: c.json) == c)
    }

    @Test func whileTheServerIsOffTheDaysWait() {
        var c = DayCredit()
        let asked = c.due(log(120), now: msk(800))
        c.take(.said(mode: "off", days: [:]), asked: asked, now: msk(800))
        #expect(c.due(log(120), now: msk(1000)).isEmpty)
        #expect(c.due(log(120), now: msk(1161)).count == 1)
        c.take(nil, asked: asked, now: msk(1161))
        #expect(c.due(log(120), now: msk(1170)).isEmpty)
        #expect(c.due(log(120), now: msk(1172)).count == 1)
        c.take(.refused, asked: asked, now: msk(1172))
        #expect(c.due(log(120), now: msk(1172 + 1430)).isEmpty)
    }

    @Test func aRaggedDaySendsItsLongestStretches() throws {
        var p = Phone()
        // Two minutes in every four, asleep between them.
        for m in stride(from: 0.0, to: 1200, by: 6) { p.silent(m, m + 2) }
        #expect(p.day().quiet.count > DayCredit.spans)
        let sent = try #require(DayCredit().due(p.log, now: msk(1300)).first?["quiet"] as? [[Int]])
        #expect(sent.count == DayCredit.spans)
        #expect(zip(sent, sent.dropFirst()).allSatisfy { $0[1] <= $1[0] })
    }

    @Test func onlyTheServersOwnAnswerIsTaken() {
        #expect(DayCredit.reply(status: 200, body: Data(#"{"ok":true,"mode":"on","exp":1,"days":{"2026-12-21":"credited"}}"#.utf8))
            == .said(mode: "on", days: ["2026-12-21": "credited"]))
        #expect(DayCredit.reply(status: 200, body: Data(#"{"ok":true,"mode":"off"}"#.utf8)) == .said(mode: "off", days: [:]))
        #expect(DayCredit.reply(status: 403, body: Data(#"{"error":"invalid code"}"#.utf8)) == .refused)
        #expect(DayCredit.reply(status: 429, body: Data(#"{"error":"too many"}"#.utf8)) == .refused)
        #expect(DayCredit.reply(status: 403, body: Data("<html>".utf8)) == nil)
        #expect(DayCredit.reply(status: 200, body: Data("<html>".utf8)) == nil)
        #expect(DayCredit.reply(status: 404, body: Data()) == nil)
    }
}

struct DaysScreenTests {
    private func day(on: Int = 0, off: Int = 0, quiet: Int = 0) throws -> DayLog.Day {
        let spans = quiet > 0 ? "[600,\(600 + quiet)]" : ""
        let json = #"{"days":{"1":{"on":\#(on),"off":\#(off),"quiet":[\#(spans)]}},"half":{"parts":[],"tries":0}}"#
        return try #require(DayLog(json: Data(json.utf8)).days[1])
    }

    @Test func aDaysStateIsTheMinutesAndTheServersWord() throws {
        #expect(try DayState(day(on: 40_000), nil) == .worked)
        #expect(try DayState(day(on: 40_000, quiet: 119), nil) == .breaks)
        #expect(try DayState(day(on: 40_000, quiet: 120), nil) == .silent)
        #expect(try DayState(day(on: 40_000, quiet: 120), "counted") == .silent)
        #expect(try DayState(day(on: 40_000, quiet: 120), DayCredit.given) == .given)
        // The day was counted by another phone of the same code, or the app was put in again.
        #expect(DayState(nil, DayCredit.given) == .given)
        #expect(DayState(nil, "traffic") == .silent)
        // Without a record, or with the phone offline all day, nothing is claimed about the VPN.
        #expect(DayState(nil, nil) == .none)
        #expect(DayState(nil, DayCredit.other) == .none)
        #expect(try DayState(day(off: 3600), nil) == .none)
        #expect(try DayState(day(on: 40_000), DayCredit.other) == .worked)
    }

    @Test func theCalendarHoldsThirtyDaysInWeeks() {
        for first in 1...7 {
            for today in 20808..<20815 {
                let weeks = DayCalendar.weeks(today: today, first: first)
                #expect(weeks.allSatisfy { $0.count == 7 })
                #expect(weeks.joined().compactMap { $0 } == Array((today - 29)...today))
            }
        }
        // 21.12.2026 is a Monday: with weeks from Monday it opens the last row, with weeks from Sunday it comes second.
        #expect(DayCalendar.weeks(today: 20808, first: 2).last == [20808, nil, nil, nil, nil, nil, nil])
        #expect(DayCalendar.weeks(today: 20808, first: 1).last == [20807, 20808, nil, nil, nil, nil, nil])
    }

    @Test func theFirstScreenTellsOfADayOnce() {
        var credit = DayCredit()
        credit.take(.said(mode: "on", days: ["2026-12-20": "traffic", "2026-12-21": DayCredit.given, "2026-12-01": DayCredit.given]), asked: [], now: msk(600, day: 20809))
        #expect(DayCalendar.news(credit, seen: "", today: 20809) == [20808])
        #expect(DayCalendar.news(credit, seen: "2026-12-20", today: 20809) == [20808])
        #expect(DayCalendar.news(credit, seen: credit.lastGiven, today: 20809).isEmpty)
        #expect(DayCalendar.news(credit, seen: "", today: 20808 + 8).isEmpty)
        // Counting only: nothing was given, so nothing is said.
        var counting = DayCredit()
        counting.take(.said(mode: "count", days: ["2026-12-21": "counted"]), asked: [], now: msk(600, day: 20809))
        #expect(DayCalendar.news(counting, seen: "", today: 20809).isEmpty)
    }

    @Test func everyWordOfTheServerHasItsText() {
        for word in ["counted", "traffic", "cap", "paused", "free", "refund", "expired", "forever", "off", "short", "date", "other", "new-word", nil] {
            let key = DayCalendar.why(word)
            #expect(L(key) != key, "\(word ?? "nil")")
        }
        for state in DayState.allCases { #expect(!state.name.hasPrefix("days_")) }
    }
}
#endif
