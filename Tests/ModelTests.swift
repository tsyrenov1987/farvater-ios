import Foundation
import NetworkExtension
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

    @Test func catalogueRefreshFollowsTheProvider() {
        #expect(CatalogueSchedule.every([]) == CatalogueSchedule.hourly)
        #expect(CatalogueSchedule.every(["", #"{"title":"x"}"#]) == CatalogueSchedule.hourly)
        #expect(CatalogueSchedule.every([#"{"update_hours":1}"#]) == 3600)
        #expect(CatalogueSchedule.every([#"{"update_hours":24}"#, #"{"update_hours":3}"#]) == 3 * 3600)
        #expect(CatalogueSchedule.every([#"{"update_hours":48}"#]) == CatalogueSchedule.most)
        #expect(CatalogueSchedule.later("restricted network: try later"))
        #expect(!CatalogueSchedule.later("not running"))
    }

    @Test func aStartThatStillProvesAsksForTheCatalogueAgain() {
        let asked = Date(timeIntervalSince1970: 1_000)
        // The catalogue just loaded and the next fetch is an hour away: while nothing gets through, it is asked for sooner.
        #expect(CatalogueSchedule.whileProving(due: asked.addingTimeInterval(3600), asked: asked) == asked.addingTimeInterval(CatalogueSchedule.retry))
        #expect(CatalogueSchedule.whileProving(due: .distantFuture, asked: asked) == asked.addingTimeInterval(CatalogueSchedule.retry))
        // One due earlier stays as it was.
        #expect(CatalogueSchedule.whileProving(due: asked.addingTimeInterval(1), asked: asked) == asked.addingTimeInterval(1))
    }

    @Test func importKeepsTheSourceItFound() {
        let f = Fetched(JSONObject(json: #"{"ok":true,"source":"https://sub.example.com/s/abc","text":"dmxlc3M6Ly8=","paths":2}"#))
        #expect(f.ok && f.source == "https://sub.example.com/s/abc" && f.paths == 2)
        #expect(Fetched(JSONObject(json: #"{"ok":false,"error":"catalogue: HTTP 404"}"#)).source.isEmpty)
    }

    @Test func statusWithoutPathsIsEmpty() {
        #expect(CoreStatus(JSONObject(json: "{}")) == .empty)
        let s = CoreStatus(
            JSONObject(json: #"{"leader":"a","flows":3,"paths":[{"id":"a","rail":"hy2","leader":true,"served":3,"blocked":1,"asleep":true,"up_bytes":4096,"down_bytes":1048576}],"recent_receipts":[{"path":"a","first_byte_ms":10}]}"#))
        #expect(s.flows == 3 && s.paths.count == 1 && s.recent.count == 1 && s.paths[0].served == 3)
        #expect(s.paths[0].asleep && s.paths[0].upBytes == 4096 && s.paths[0].downBytes == 1_048_576)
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
        // The Swift engine's words (Core.describe).
        #expect(CatalogueProblem(error: "transport(\"POSIXErrorCode(rawValue: 54): Connection reset by peer\")") == .connect)
        #expect(CatalogueProblem(error: "transport(\"POSIXErrorCode(rawValue: 60): Operation timed out\")") == .timeout)
        #expect(CatalogueProblem(error: "transport(\"-65554: NoSuchRecord\")") == .host)
        #expect(CatalogueProblem(error: "transport(\"subscription: HTTP 404\")") == .http(404))
        #expect(CatalogueProblem(error: "transport(\"listing: neither JSON, nor links, nor base64\")") == .format)
        #expect(CatalogueProblem(error: "transport(\"listing: no path this client knows\")") == .noPaths)
        #expect(CatalogueProblem(error: "alert(40)") == .tls)
        #expect(CatalogueProblem(error: "untrusted(\"joinorden.com\")") == .tls)
        #expect(CatalogueProblem(error: "closed") == .connect)
        #expect(CatalogueProblem(error: "timeout") == .timeout)
        for e in ["no such host", "timeout", "closed"] { #expect(CatalogueProblem(error: e)?.unread == true) }
        for e in ["HTTP 404", "catalogue has no supported paths", "alert(40)"] { #expect(CatalogueProblem(error: e)?.unread == false) }
        #expect(CatalogueProblem(error: "") == nil)
        #expect(CatalogueProblem(error: "something new") == nil)
    }
}

struct CoreTests {
    @Test func networkNamesBecomeThePilotsKeys() {
        #expect(Core.networkKey("cellular") == "cell")
        #expect(Core.networkKey("Ethernet") == "wired")
        #expect(Core.networkKey("wifi:ab12") == "wifi:ab12")
    }

    @Test func journalNotesKeepTheirMeaning() {
        let lead = Core.journalEntry("leader: fi-1 (faster by 40%)")
        #expect(lead["Act"] as? String == "lead_change" && lead["Path"] as? String == "fi-1" && lead["Why"] as? String == "faster by 40%")
        let trip = Core.journalEntry("de-2: tripped, reset")
        #expect(trip["Act"] as? String == "trip" && trip["Path"] as? String == "de-2" && trip["Why"] as? String == "reset")
        #expect(Core.journalEntry("network: cell")["Act"] as? String == "network")
    }

    @Test func unreadableCataloguesAreLeftOutOfAMerge() {
        let merged = JSONObject(json: Core.mergeCatalogues(Core.json(["not a catalogue"])))
        #expect(!merged.bool("ok"))
    }

    @Test func footprintIsMeasured() {
        #expect(Core.footprint() > 0)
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
    private func tempFile() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("cat-\(UUID().uuidString).json") }

    @Test func savesAndReloads() throws {
        let file = tempFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let a = CatalogueStore(file: file)
        #expect(!a.present)
        a.save(source: "https://example.com/c", fetched: Fetched(ok: true, text: "vless://x", paths: 3, title: "T"))
        let b = CatalogueStore(file: file)
        #expect(b.entries.count == 1 && b.source == "https://example.com/c" && b.entries[0].saved == "vless://x" && b.paths == 3)
        let before = b.updatedMs
        b.refreshed(source: "https://example.com/c", title: "", paths: 5, atMs: before - 1)  // older than the save: ignored
        #expect(b.paths == 3)
        b.refreshed(source: "https://example.com/c", title: "", paths: 5, atMs: before + 1)
        #expect(b.paths == 5 && b.entries[0].title == "T")
        // The end of the term the tunnel was told reaches the card, and an older word does not undo it.
        b.refreshed(source: "https://example.com/c", title: "", paths: 5, atMs: before + 2, provider: #"{"expire":1801071308}"#)
        #expect(Provider(json: b.entries[0].provider)?.expire == 1_801_071_308 && b.entries[0].providerMs == before + 2)
        b.refreshed(source: "https://example.com/c", title: "", paths: 5, atMs: before + 3)
        #expect(Provider(json: b.entries[0].provider)?.expire == 1_801_071_308)
        let values = try file.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }

    @Test func readsTheSingleCatalogueOfTheFirstVersion() throws {
        let file = tempFile()
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(#"{"source":"https://example.com/c","saved":"vless://x","title":"T","paths":3,"updated_ms":7}"#.utf8).write(to: file)
        let c = CatalogueStore(file: file)
        #expect(c.entries == [CatalogueEntry(source: "https://example.com/c", saved: "vless://x", title: "T", paths: 3, updatedMs: 7, providerMs: 7)])
    }

    @Test func aNewCodeReplacesTheOneBefore() {
        let file = tempFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let c = CatalogueStore(file: file)
        let f = Fetched(ok: true, text: "t", paths: 2, title: "")
        c.save(source: "https://joinorden.com/hsub/ORDEN-AAAAA-11111", fetched: f)
        c.save(source: "https://joinorden.com/hsub/ORDEN-BBBBB-22222", fetched: f)
        #expect(c.entries.map(\.source) == ["https://joinorden.com/hsub/ORDEN-BBBBB-22222"] && c.paths == 2)
        #expect(c.code == "ORDEN-BBBBB-22222")
        #expect(CatalogueStore(file: file).entries.count == 1)
    }

    @Test func theProviderSaysWhichCodeItIs() {
        let file = tempFile()
        defer { try? FileManager.default.removeItem(at: file) }
        let c = CatalogueStore(file: file)
        c.save(source: "https://joinorden.com/hsub/ORDEN-AAAAA-11111", fetched: Fetched(ok: true, text: "t", paths: 1, provider: #"{"code":"ORDEN-CCCCC-33333"}"#))
        #expect(c.code == "ORDEN-CCCCC-33333")
    }

    @Test func anOlderBuildsListKeepsItsMainCatalogueOnly() throws {
        let file = tempFile()
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(#"{"catalogues":[{"source":"https://a.example/s"},{"source":"https://b.example/s"}]}"#.utf8).write(to: file)
        #expect(CatalogueStore(file: file).entries.map(\.source) == ["https://a.example/s"])
    }

    @Test func theTunnelReadsBothConfigurations() {
        let list = TunnelIPC.catalogues([TunnelIPC.sourcesKey: ["a", "", "b"], TunnelIPC.savedListKey: ["sa"]])
        #expect(list.map(\.source) == ["a", "b"] && list.map(\.saved) == ["sa", ""])
        let first = TunnelIPC.catalogues([TunnelIPC.sourceKey: "a", TunnelIPC.savedKey: "sa"])
        #expect(first.map(\.source) == ["a"] && first.map(\.saved) == ["sa"])
        #expect(TunnelIPC.catalogues([:]).isEmpty)
    }
}

@MainActor
struct RulesTests {
    /// Each rule as one word: its action and the network it matches.
    private func shape(_ rules: [NEOnDemandRule]) -> [String] {
        rules.map { r in
            let net = r.interfaceTypeMatch == .wiFi ? "wifi" : r.interfaceTypeMatch == .cellular ? "cellular" : "any"
            switch r.action {
            case .connect: return "connect \(net)"
            case .disconnect: return "disconnect \(net) \((r.ssidMatch ?? []).joined(separator: ","))"
            case .ignore: return "ignore \(net)"
            default: return "other"
            }
        }
    }

    @Test func nothingChosenMeansNoRules() {
        #expect(RulesStore.rules(cellular: false, wifi: false, trusted: []).isEmpty)
        // Trusted networks alone change nothing: there is no connect rule to make an exception to.
        #expect(RulesStore.rules(cellular: false, wifi: false, trusted: ["Home"]).isEmpty)
    }

    @Test func trustedNetworksComeFirst() {
        #expect(shape(RulesStore.rules(cellular: true, wifi: false, trusted: [])) == ["connect cellular", "ignore any"])
        #expect(
            shape(RulesStore.rules(cellular: true, wifi: true, trusted: ["Home", "Office"]))
                == ["disconnect wifi Home,Office", "connect wifi", "connect cellular", "ignore any"])
    }

    @Test func storeKeepsTheChoice() throws {
        let name = "rules-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let a = RulesStore(defaults: defaults)
        a.set(cellular: true)
        a.trust(" Home ")
        a.trust("Home")
        a.trust("")
        let b = RulesStore(defaults: defaults)
        #expect(b.cellular && !b.wifi && b.trusted == ["Home"])
        b.distrust("Home")
        #expect(RulesStore(defaults: defaults).trusted.isEmpty)
    }
}

/// Sites around the tunnel: what was pasted becomes the names the core matches, kept between launches.
@MainActor
struct DirectStoreTests {
    @Test func keepsTheSitesTheCoreReads() throws {
        let name = "direct-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let a = DirectStore(defaults: defaults)
        #expect(a.add("https://Online.Sberbank.ru/login, Сбербанк.рф"))
        #expect(a.add("online.sberbank.ru"))  // already there: a site all the same, kept once
        #expect(!a.add("nonsense"))
        let b = DirectStore(defaults: defaults)
        #expect(b.names == ["online.sberbank.ru", "сбербанк.рф"])
        b.remove("online.sberbank.ru")
        #expect(DirectStore(defaults: defaults).names == ["сбербанк.рф"])
    }
}

/// Work on the one VPN configuration goes in turns, and the newest wish wins.
@MainActor
struct TurnsTests {
    @Test func aStopDuringAConnectIsDoneAfterItAndEndsIt() async {
        let turns = Turns()
        var log: [String] = []
        let connect = turns.wish()
        async let first: Void = turns.run {
            log.append("saving")
            try? await Task.sleep(for: .milliseconds(50))
            log.append(turns.stands(connect) ? "started" : "gave up")
        }
        try? await Task.sleep(for: .milliseconds(10))
        turns.wish()
        await turns.run { log.append("stopped") }
        await first
        #expect(log == ["saving", "gave up", "stopped"])
    }

    @Test func turnsKeepTheirOrder() async {
        let turns = Turns()
        var log: [Int] = []
        let all = (0..<5).map { n in
            Task { @MainActor in
                await turns.run {
                    try? await Task.sleep(for: .milliseconds(10 - 2 * n))
                    log.append(n)
                }
            }
        }
        for t in all { await t.value }
        #expect(log == [0, 1, 2, 3, 4])
    }
}

/// What Orden's server answers to a redeemed transaction.
struct SubscriptionStoreTests {
    @Test func aDeletedAccountIsNotOpenedAgainByARenewal() {
        let deleted = Date(timeIntervalSince1970: 1_000_000)
        func skips(renewal: Bool, _ after: TimeInterval, erased: Date? = deleted, signedIn: Bool = false) -> Bool {
            SubscriptionStore.skips(renewal: renewal, made: deleted + after, erasedAt: erased, signedIn: signedIn)
        }
        #expect(skips(renewal: true, 3600))
        #expect(skips(renewal: false, -3600))
        // Subscribed anew since then, in the App Store's settings: the person's own wish.
        #expect(!skips(renewal: false, 3600))
        // Signed in with a code, or never deleted: every transaction counts.
        #expect(!skips(renewal: true, 3600, signedIn: true))
        #expect(!skips(renewal: true, 3600, erased: nil))
    }

    /// A purchase leads to the code A; `mine` is the link the app is in with, `error` what Orden says of it, `meanwhile`
    /// the link once the server has answered (`early`: before its catalogue was asked for).
    @MainActor private func taken(
        asked: Bool, mine: String?, error: String = "", meanwhile: String?? = .none, early: Bool = false
    ) async -> String? {
        var now = mine
        if early, let meanwhile { now = meanwhile }
        return await SubscriptionStore.accepted("A", asked: asked, before: mine, current: { now }) { link in
            if let meanwhile { now = meanwhile }
            return link == "A" ? Fetched(ok: true, paths: 3, source: linkA) : Fetched(ok: error.isEmpty, error: error)
        }?.source
    }
    private let linkA = "https://joinorden.com/hsub/ORDEN-AAAAA-11111", linkB = "https://joinorden.com/hsub/ORDEN-BBBBB-22222"

    @Test func afterAPaymentTheCatalogueIsAskedForUntilOrdenAnswers() {
        let settled = { (f: Fetched, justPaid: Bool) in SubscriptionStore.settled(linkA, f, justPaid: justPaid) }
        #expect(settled(Fetched(ok: true, paths: 3, source: linkA), true))
        for error in ["timeout", "transport(\"subscription: HTTP 403: Forbidden\")", "transport(\"subscription: HTTP 403: monthly_limit\")"] {
            #expect(!settled(Fetched(ok: false, error: error), false))
        }
        for word in ["revoked", "expired"] {
            let refused = Fetched(ok: false, error: "transport(\"subscription: HTTP 403: \(word)\")")
            #expect(settled(refused, false))
            // Just paid: the servers may not know of it yet.
            #expect(!settled(refused, true))
        }
    }

    @Test func aRenewalLeavesAnotherWorkingCodeAlone() async {
        #expect(await taken(asked: false, mine: linkB) == nil)
        // Only a code that is over gives way: one at its limit works again by itself, and silence says nothing.
        #expect(await taken(asked: false, mine: linkB, error: "transport(\"subscription: HTTP 403: expired\")") == linkA)
        #expect(await taken(asked: false, mine: linkB, error: "transport(\"subscription: HTTP 404: revoked\")") == linkA)
        for error in ["daily_limit", "monthly_limit"] {
            #expect(await taken(asked: false, mine: linkB, error: "transport(\"subscription: HTTP 403: \(error)\")") == nil)
        }
        #expect(await taken(asked: false, mine: linkB, error: "timeout") == nil)
        // Renewed for the code in use, or nobody is in: taken.
        #expect(await taken(asked: false, mine: linkA) == linkA)
        #expect(await taken(asked: false, mine: nil) == linkA)
        // Bought or restored: the person's wish, whatever code was there.
        #expect(await taken(asked: true, mine: linkB) == linkA)
    }

    @Test(arguments: [true, false])
    func whatThePersonDidMeanwhileStands(_ asked: Bool) async {
        // The account was deleted, or another code typed in, while the server answered.
        #expect(await taken(asked: asked, mine: linkA, meanwhile: .some(nil)) == nil)
        #expect(await taken(asked: asked, mine: nil, meanwhile: linkB) == nil)
        #expect(await taken(asked: asked, mine: nil, meanwhile: linkB, early: true) == nil)
        #expect(await taken(asked: asked, mine: linkA, meanwhile: .some(nil), early: true) == nil)
        #expect(await taken(asked: asked, mine: linkB, error: "transport(\"subscription: HTTP 403: expired\")", meanwhile: "C") == nil)
        // The same code typed in by hand is no other wish.
        #expect(await taken(asked: asked, mine: nil, meanwhile: linkA) == linkA)
    }

    @Test func theCodeComesOnlyWithASuccessfulAnswer() {
        func answer(_ status: Int, _ body: String) -> (code: String, fresh: Bool)? {
            SubscriptionStore.redeemed(status: status, body: Data(body.utf8))
        }
        let known = answer(200, #"{"ok":true,"code":"ORDEN-AAAAA-11111","exp":1,"granted":true}"#)
        #expect(known?.code == "ORDEN-AAAAA-11111" && known?.fresh == false)
        #expect(answer(200, #"{"ok":true,"code":"ORDEN-AAAAA-11111","fresh":true}"#)?.fresh == true)
        #expect(answer(403, #"{"ok":true,"code":"ORDEN-AAAAA-11111"}"#)?.code == nil)
        #expect(answer(200, #"{"ok":false,"code":"ORDEN-AAAAA-11111"}"#)?.code == nil)
        #expect(answer(200, #"{"ok":true,"code":"x"}"#)?.code == nil)
        #expect(answer(400, #"{"error":"receipt"}"#)?.code == nil)
    }

    @Test func receiptsGoToOrdensDoorsFirst() {
        #expect(SubscriptionStore.redeemURLs.count == 3 && SubscriptionStore.redeemURLs.allSatisfy { $0.hasSuffix("/apple/redeem") })
        #expect(AccountDeletion.urls.count == 3 && AccountDeletion.urls.allSatisfy { $0.hasSuffix("/account/delete") })
        // The spare door is a CDN that answers a POST with 413.
        #expect((SubscriptionStore.redeemURLs + AccountDeletion.urls + Journal.report).allSatisfy { !$0.hasPrefix(OrdenMirror.spareDoor) })
    }
}

struct WidgetTimelineTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)
    private var nowMs: Int64 { Int64(now.timeIntervalSince1970 * 1000) }

    @Test func withoutACodeOrTunnelNothingIsScheduled() {
        let on = WidgetShared.Tunnel(phase: "on", sinceMs: nowMs, checkedMs: nowMs)
        let locked = WidgetShared.timeline(access: false, tunnel: on, now: now)
        #expect(locked.entries.map(\.shown) == [.locked] && locked.reload == nil)
        let off = WidgetShared.timeline(access: true, tunnel: WidgetShared.Tunnel(phase: "off", checkedMs: nowMs), now: now)
        #expect(off.entries.map(\.shown) == [.off] && off.reload == nil)
        #expect(WidgetShared.timeline(access: true, tunnel: nil, now: now).entries.map(\.shown) == [.off])
    }

    @Test func connectedOnlyWhileTheHeartbeatIsFresh() {
        let checked = nowMs - 60_000
        let t = WidgetShared.timeline(access: true, tunnel: WidgetShared.Tunnel(phase: "on", sinceMs: 5, checkedMs: checked), now: now)
        let staleAt = now - 60 + WidgetShared.freshFor
        #expect(t.entries.map(\.shown) == [.on(sinceMs: 5, checkedMs: checked), .stale(checkedMs: checked)])
        #expect(t.entries.map(\.at) == [now, staleAt] && t.reload == staleAt)
    }

    @Test func aSilentTunnelIsNeverShownConnected() {
        let checked = nowMs - Int64(WidgetShared.freshFor * 1000) - 1
        for phase in ["on", "proving", "loading"] {
            let t = WidgetShared.timeline(access: true, tunnel: WidgetShared.Tunnel(phase: phase, sinceMs: 5, checkedMs: checked), now: now)
            #expect(t.entries.map(\.shown) == [.stale(checkedMs: checked)])
            #expect(t.reload == now + WidgetShared.freshFor)
        }
    }
}

/// The core keeps what it learned per network under these keys; the Android app's names reach the same ones.
struct NetworkKeyTests {
    @Test func wifiIsToldApartByItsGateways() {
        let home = NetworkKey.of(wifi: true, cellular: true, wired: false, gateways: ["192.168.1.1", "fe80::1%en0"])
        #expect(home == NetworkKey.of(wifi: true, cellular: false, wired: false, gateways: ["fe80::1%en0", "192.168.1.1"]))
        #expect(home?.count == "wifi:".count + 8 && home?.hasPrefix("wifi:") == true)
        #expect(home != NetworkKey.of(wifi: true, cellular: false, wired: false, gateways: ["10.0.0.1"]))
        #expect(NetworkKey.of(wifi: true, cellular: false, wired: false, gateways: []) == "wifi")
        #expect(NetworkKey.of(wifi: false, cellular: true, wired: false, gateways: ["10.64.64.64"]) == "cell")
        #expect(NetworkKey.of(wifi: false, cellular: false, wired: true, gateways: []) == "wired")
        #expect(NetworkKey.of(wifi: false, cellular: false, wired: false, gateways: []) == nil)
    }

    @Test func onlyAnotherNetworkIsTold() {
        #expect(NetworkKey.change(from: "", to: "cell") == "cell")
        #expect(NetworkKey.change(from: "cell", to: "wifi:0a1b2c3d") == "wifi:0a1b2c3d")
        #expect(NetworkKey.change(from: "wifi:0a1b2c3d", to: "cell") == "cell")
        #expect(NetworkKey.change(from: "cell", to: "cell") == nil)
        #expect(NetworkKey.change(from: "cell", to: nil) == nil)
        // A Wi-Fi reported for a moment without its gateways is the one the phone is on.
        #expect(NetworkKey.change(from: "wifi:0a1b2c3d", to: "wifi") == nil)
        #expect(NetworkKey.change(from: "cell", to: "wifi") == "wifi")
    }
}
