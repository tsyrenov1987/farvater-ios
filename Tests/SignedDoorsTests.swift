#if ORDEN_CODE
import CryptoKit
import Foundation
import Testing

@testable import Farvater

struct SignedDoorsTests {
    private let now: Int64 = 1_800_000_000

    /// As Orden's sign-bootstrap.sh makes it: base64url(payload) "." base64url(DER signature), no padding.
    private func blob(_ k: P256.Signing.PrivateKey, _ payload: String) -> String {
        let sig = try! k.signature(for: Data(payload.utf8))
        return b64url(Data(payload.utf8)) + "." + b64url(sig.derRepresentation)
    }

    private func b64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    @Test func aSignedFreshListGivesItsHttpsOrigins() {
        let k = P256.Signing.PrivateKey()
        let list = "https://a.example,https://b.example/, http://c.example,https://a.example,https://d.example/x,https://u@e.example,https://f.example?q"
        let good = blob(k, "v1|\(list)|\(now - 3600)")
        #expect(SignedDoors.verify(good, key: k.publicKey, now: now) == ["https://a.example", "https://b.example"])
        // The resolver may keep the padding.
        #expect(SignedDoors.verify(good.replacingOccurrences(of: ".", with: "==."), key: k.publicKey, now: now).count == 2)
    }

    @Test func anythingElseGivesNoDoors() {
        let k = P256.Signing.PrivateKey()
        let list = "https://a.example"
        let good = blob(k, "v1|\(list)|\(now)")
        let halves = good.split(separator: ".")
        let tampered = b64url(Data("v1|https://evil.example|\(now)".utf8)) + "." + halves[1]
        for (name, b) in [
            ("other key", blob(P256.Signing.PrivateKey(), "v1|\(list)|\(now)")),
            ("tampered", tampered),
            ("stale", blob(k, "v1|\(list)|\(now - 91 * 24 * 3600)")),
            ("ahead", blob(k, "v1|\(list)|\(now + 48 * 3600)")),
            ("version", blob(k, "v2|\(list)|\(now)")),
            ("no time", blob(k, "v1|\(list)")),
            ("no signature", String(halves[0])),
            ("broken signature", String(halves[0]) + ".!!"),
            ("empty", ""),
        ] {
            #expect(SignedDoors.verify(b, key: k.publicKey, now: now).isEmpty, "\(name)")
        }
    }

    @Test func theBuiltInKeyIsP256() throws {
        let der = try #require(Data(base64Encoded: SignedDoors.key))
        _ = try P256.Signing.PublicKey(derRepresentation: der)
    }

    @Test func aLongRecordIsJoined() {
        // 1.1.1.1 and 8.8.8.8 hand a 265-character record back as two quoted strings; other types are left out.
        let json = #"{"Status":0,"Answer":[{"name":"_ob.orden.club","type":5,"data":"x."},{"name":"_ob.orden.club","type":16,"TTL":300,"data":"\"abc\" \"def.gh\""}]}"#
        #expect(SignedDoors.joined(Data(json.utf8)) == "abcdef.gh")
        #expect(SignedDoors.joined(Data("{}".utf8)) == "")
        #expect(SignedDoors.joined(Data("not json".utf8)) == "")
    }

    /// FARVATER_LIVE_TXT=1 (TEST_RUNNER_FARVATER_LIVE_TXT=1 through xcodebuild) reads the published list through the real resolvers.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["FARVATER_LIVE_TXT"] == "1"))
    func thePublishedListVerifies() {
        let doors = SignedDoors.fetch()
        #expect(!doors.isEmpty)
        print("\(doors.count) doors verified")
    }
}
#endif
