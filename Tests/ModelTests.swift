import Foundation
import Testing

@testable import Farvater

/// The core's JSON as the extension forwards it: Go leaves empty fields out.
struct CoreJSONTests {
    @Test func proofReadsWhatTheCoreWrites() {
        let p = Proof(JSONObject(json: #"{"ok":true,"bytes":262144,"ms":905,"first_byte_ms":412,"path":"de2","rail":"reality"}"#))
        #expect(p == Proof(ok: true, bytes: 262_144, ms: 905, firstByteMs: 412, path: "de2", rail: "reality", error: ""))
        let failed = Proof(JSONObject(json: #"{"ms":15000,"error":"context deadline exceeded"}"#))
        #expect(!failed.ok && failed.error == "context deadline exceeded" && failed.path.isEmpty)
    }

    @Test func receiptDefaultsMatchTheCore() {
        // No first byte and no wire: the core leaves them out; they read as -1, not 0.
        let r = Receipt(JSONObject(json: #"{"at_ms":5,"path":"p","end":"closed","dst":"example.com"}"#))
        #expect(r.firstByteMs == -1 && r.wireMs == -1 && r.ending == .closed)
    }

    @Test func statusWithoutPathsIsEmpty() {
        #expect(CoreStatus(JSONObject(json: "{}")) == .empty)
        let s = CoreStatus(
            JSONObject(json: #"{"leader":"a","flows":3,"paths":[{"id":"a","rail":"hy2","leader":true,"served":3,"blocked":1}],"recent_receipts":[{"path":"a","first_byte_ms":10}]}"#))
        #expect(s.flows == 3 && s.paths.count == 1 && s.recent.count == 1 && s.paths[0].served == 3)
    }
}

struct VerdictTests {
    private func receipt(sig: String = "", firstByte: Int64 = -1, end: String = "") -> Receipt {
        Receipt(end: end, firstByteMs: firstByte, sig: sig)
    }

    @Test func endingsFollowTheBreakersVerdict() {
        #expect(receipt(firstByte: 120).ending == .delivered)
        #expect(receipt().ending == .closed)
        #expect(receipt(sig: "reset", firstByte: 50).ending == .reset)
        #expect(receipt(sig: "handshake").ending == .handshake)
        #expect(receipt(sig: "blackhole").ending == .silence)
        #expect(receipt(sig: "throttle", firstByte: 80).ending == .stall)
        #expect(receipt(sig: "throttle", firstByte: 80, end: "timeout").ending == .timeout)
    }

    @Test func shareCountsOnlyVerdicts() {
        // A path with no verdicts has no share: the Beta prior's 50 % must never reach the screen.
        #expect(PathState(delivMean: 0.5, receipts: 4).servedShare == nil)
        #expect(PathState(served: 3, blocked: 1).servedShare == 0.75)
    }

    @Test func labelHidesBareAddresses() {
        #expect(PathState(id: "1.2.3.4:443", server: "1.2.3.4:443").label == nil)
        #expect(PathState(id: "1.2.3.4:443#2", server: "1.2.3.4:443").label == nil)
        #expect(PathState(id: "Frankfurt", server: "1.2.3.4:443").label == "Frankfurt")
    }

    @Test func moodAndRanking() {
        let now: Int64 = 1_000_000
        let paths = [
            PathState(id: "untried"),
            PathState(id: "weak", delivMean: 0.4, receipts: 5),
            PathState(id: "lead", leader: true, delivMean: 0.7, receipts: 9),
            PathState(id: "strong", delivMean: 0.9, receipts: 7, tripped: "reset", trippedLeftMs: 30_000),
            PathState(id: "scout", delivMean: 0.2, receipts: 1),
        ]
        let s = CoreStatus(paths: paths, recent: [Receipt(atMs: now - 10_000, path: "scout", explore: true)])
        #expect(s.ranked.map(\.id) == ["lead", "strong", "weak", "scout", "untried"])
        #expect(s.mood(paths[2], nowMs: now) == .leading)
        #expect(s.mood(paths[3], nowMs: now) == .benched)
        #expect(s.mood(paths[4], nowMs: now) == .scouting)
        #expect(s.mood(paths[4], nowMs: now + 120_000) == .reserve)
    }

    @Test func catalogueErrorsAreClassified() {
        #expect(CatalogueProblem(error: "catalogue: HTTP 403 Forbidden") == .http(403))
        #expect(CatalogueProblem(error: "dial tcp: lookup x.example: no such host") == .host)
        #expect(CatalogueProblem(error: "Get \"https://x\": context deadline exceeded") == .timeout)
        #expect(CatalogueProblem(error: "tls: failed to verify certificate: x509") == .tls)
        #expect(CatalogueProblem(error: "catalogue has no supported paths") == .noPaths)
        #expect(CatalogueProblem(error: "path 3: bad port") == .path)
        #expect(CatalogueProblem(error: "neither JSON nor a subscription") == .format)
        #expect(CatalogueProblem(error: "read: connection reset by peer") == .connect)
        #expect(CatalogueProblem(error: "") == nil)
        #expect(CatalogueProblem(error: "something new") == nil)
    }
}

struct HevConfigTests {
    @Test func yamlCarriesTheSessionAndTheIOSLimits() {
        let y = HevConfig.yaml(socksPort: 34567, user: "USER2", pass: "PASS7")
        #expect(y.contains("port: 34567"))
        #expect(y.contains("username: 'USER2'") && y.contains("password: 'PASS7'"))
        #expect(y.contains("address: 198.18.0.2") && y.contains("network: 100.64.0.0"))
        #expect(y.contains("tcp-buffer-size: 4096") && y.contains("max-session-count: 1200"))
    }
}

struct FormatTests {
    @Test func numbersFollowTheDesignCode() {
        let ru = Locale(identifier: "ru_RU"), en = Locale(identifier: "en_US")
        #expect(Fmt.num(1.25, decimals: 1, locale: ru) == "1,2" || Fmt.num(1.25, decimals: 1, locale: ru) == "1,3")
        #expect(Fmt.num(2.0, decimals: 1, locale: en) == "2")
        #expect(Fmt.num(1234.0, decimals: 0, locale: en) == "1234")
    }
}

@MainActor
struct TunnelStateTests {
    @Test func silenceNeedsBothTheSystemAndTheQuiet() {
        let now = Date()
        #expect(TunnelController.silent(connected: true, lastAnswer: now.addingTimeInterval(-7), now: now))
        #expect(!TunnelController.silent(connected: true, lastAnswer: now.addingTimeInterval(-2), now: now))
        #expect(!TunnelController.silent(connected: false, lastAnswer: .distantPast, now: now))
    }

    @Test func comingBackFromTheBackgroundIsNotSilence() {
        let t0 = Date()
        // Polling every 2 s: silence counts from the last answer.
        #expect(TunnelController.quietSince(lastAnswer: t0, lastAsk: t0.addingTimeInterval(6), now: t0.addingTimeInterval(8)) == t0)
        // Suspended for two minutes: it counts from the first ask after, so one slow answer isn't silence.
        let back = t0.addingTimeInterval(120)
        let since = TunnelController.quietSince(lastAnswer: t0, lastAsk: t0, now: back)
        #expect(!TunnelController.silent(connected: true, lastAnswer: since, now: back.addingTimeInterval(3)))
        #expect(TunnelController.silent(connected: true, lastAnswer: since, now: back.addingTimeInterval(7)))
    }

    @Test func reportsBecomeStates() {
        let t = TunnelController()
        t.apply(JSONObject(json: #"{"phase":"proving","attempt":2,"error":"EOF","progress":{"bytes":1024,"total":262144}}"#), full: false)
        #expect(t.state == .proving(attempt: 2, error: "EOF"))
        #expect(t.progress == Progress(bytes: 1024, total: 262_144))
        t.apply(
            JSONObject(json: #"{"phase":"on","proof":{"ok":true,"bytes":262144,"ms":900,"rail":"xhttp"},"since_ms":7,"from_saved":true,"status":{"flows":2,"paths":[{"id":"a"}]},"peak_footprint":31457280}"#),
            full: true)
        #expect(t.state == .on(proof: Proof(ok: true, bytes: 262_144, ms: 900, rail: "xhttp"), sinceMs: 7, fromSaved: true))
        #expect(t.status.flows == 2 && t.footprint.peak == 31_457_280)
    }
}

@MainActor
struct CatalogueStoreTests {
    @Test func savesAndReloads() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("cat-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let a = CatalogueStore(file: file)
        #expect(!a.present)
        a.save(source: "https://example.com/c", fetched: Fetched(ok: true, text: "vless://x", paths: 3, title: "T"))
        let b = CatalogueStore(file: file)
        #expect(b.source == "https://example.com/c" && b.saved == "vless://x" && b.paths == 3 && b.title == "T")
        let before = b.updatedMs
        b.refreshed(title: "", paths: 5, atMs: before - 1)  // older than the save: ignored
        #expect(b.paths == 3)
        b.refreshed(title: "", paths: 5, atMs: before + 1)
        #expect(b.paths == 5 && b.title == "T")
        let values = try file.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }
}
