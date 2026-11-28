import Foundation
import Testing

@testable import Farvater

struct ReachTests {
    @Test func anAnswerIsJudgedByItsCode() {
        #expect(Reach.judge(accepted: [], code: 204) == .answers)
        // An API without a key says 401 where it serves.
        #expect(Reach.judge(accepted: [401], code: 401) == .answers)
        #expect(Reach.judge(accepted: [], code: 401) == .code)
        #expect(Reach.judge(accepted: [401], code: 403) == .refused)
        #expect(Reach.judge(accepted: [], code: 451) == .refused)
        #expect(Reach.judge(accepted: [], code: 0) == .silent)
    }

    @Test func whatIsTypedBecomesAnHttpsAddress() {
        #expect(Reach.address(" example.com ") == "https://example.com")
        #expect(Reach.address("http://example.com/a") == "https://example.com/a")
        #expect(Reach.address("HTTPS://example.com") == "HTTPS://example.com")
        #expect(Reach.address("ftp://example.com") == nil)
        #expect(Reach.address("example") == nil)
        #expect(Reach.address("two words.com") == nil)
        #expect(Reach.address("") == nil)
    }
}

struct TrafficTests {
    @Test func bytesAddUpByDayAndOldDaysGo() {
        var log = TrafficLog(json: nil)
        log.add(day: 100, up: 1, down: 10)
        log.add(day: 100, up: 2, down: 20)
        log.add(day: 129, up: 5, down: 50)
        #expect(log.last(2, today: 129) == [.init(day: 128, up: 0, down: 0), .init(day: 129, up: 5, down: 50)])
        #expect(log.last(30, today: 129).first == .init(day: 100, up: 3, down: 30))
        log.add(day: 130, up: 1, down: 1)
        #expect(log.last(31, today: 130).first == .init(day: 100, up: 0, down: 0))
        #expect(TrafficLog(json: log.json) == log)
    }

    @Test func aBrokenRecordStartsAgain() {
        #expect(TrafficLog(json: Data("nonsense".utf8)) == TrafficLog(json: nil))
        #expect(TrafficLog(json: Data(#"{"100":[1,2],"x":[3,4]}"#.utf8)) == TrafficLog(json: nil))
    }

    @Test func theMeterCountsOnlyWhatIsNew() {
        var m = TrafficMeter()
        #expect(m.since(up: 10, down: 100) == (10, 100))
        #expect(m.since(up: 15, down: 130) == (5, 30))
        // The core started over: its totals are all new.
        #expect(m.since(up: 3, down: 7) == (3, 7))
    }

    @Test func theDayIsTheOneOnThePhonesClock() {
        let chicago = TimeZone(identifier: "America/Chicago")!
        // 03:00 UTC on 29.11.2026 is still the evening of the 28th in Chicago.
        let now = Date(timeIntervalSince1970: 1_795_921_200)
        #expect(TrafficLog.today(now, zone: TimeZone(identifier: "UTC")!) == TrafficLog.today(now, zone: chicago) + 1)
    }
}
