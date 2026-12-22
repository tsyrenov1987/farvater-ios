import Engine
import Foundation
import Testing

@testable import Farvater

/// The engine's card: the app has a view of the same name, and `#require` takes no module name inside.
private typealias Way = Engine.PathCard

/// What the check of the network makes of the routes' answers.
struct CheckTests {
    private func route(_ id: String, rail: String = "reality", exit: String = "nl", bytes: Int = 0, ms: Int64 = 0, ok: Bool = false) -> RouteResult {
        RouteResult(id: id, rail: rail, exit: exit, bytes: bytes, ms: ms, firstByteMs: ms / 2, done: true, ok: ok)
    }

    @Test func theQuickestWholeAnswerIsTheBest() {
        let r = [route("cut", bytes: 200_000, ms: 10), route("slow", bytes: 262_144, ms: 900, ok: true), route("quick", bytes: 262_144, ms: 300, ok: true)]
        #expect(RouteCheck.best(of: r)?.id == "quick")
        // Nothing arrived whole: there is no best route to name.
        #expect(RouteCheck.best(of: [r[0]]) == nil)
    }

    @Test func theListPutsWhatArrivedFirst() {
        let r = [route("silent"), route("cut", bytes: 200_000), route("slow", bytes: 262_144, ms: 900, ok: true), route("quick", bytes: 262_144, ms: 300, ok: true), route("silent2")]
        #expect(RouteCheck.sorted(r).map(\.id) == ["quick", "slow", "cut", "silent", "silent2"])
    }

    /// The headline agrees with both of its numbers in either language.
    @Test(arguments: [
        ("ru", 1, 1, "Доставил 1 из 1 пути"), ("ru", 1, 21, "Доставил 1 из 21 пути"), ("ru", 0, 2, "Доставили 0 из 2 путей"),
        ("ru", 21, 47, "Доставил 21 из 47 путей"), ("ru", 14, 14, "Доставили 14 из 14 путей"),
        ("en", 1, 1, "1 of 1 route delivered"), ("en", 14, 14, "14 of 14 routes delivered"),
    ])
    func theHeadlineAgreesWithItsNumbers(_ lang: String, _ got: Int, _ of: Int, _ text: String) throws {
        let bundle = try #require(Bundle.main.path(forResource: lang, ofType: "lproj").flatMap(Bundle.init(path:)))
        let format = bundle.localizedString(forKey: "check_result", value: nil, table: nil)
        #expect(String(format: format, locale: Locale(identifier: lang), got, of) == text)
    }

    @Test func theCompassDrawsOneRayPerRoute() {
        var waiting = route("waiting")
        waiting.done = false
        let s = RouteCheck.status(of: [route("cut", bytes: 131_072), route("quick", bytes: 262_144, ms: 300, ok: true), route("silent"), waiting])
        #expect(s.leader == "quick")
        #expect(s.paths.map(\.id) == ["cut", "quick", "silent", "waiting"])
        #expect(s.paths.map(\.delivMean) == [0.5, 1, 0, 0])
        #expect(s.paths.map { !$0.tripped.isEmpty } == [false, false, true, false])
        #expect(s.paths.map(\.leader) == [false, true, false, false])
    }

    @Test func routesAreNamedByCountryAndWay() {
        let names = RouteCheck.titles([route("a"), route("b"), route("c", rail: "hy2", exit: "de"), route("d", exit: "")], locale: Locale(identifier: "en"))
        #expect(names["a"]?.hasPrefix("Netherlands · ") == true)
        #expect(Set(names.values).count == 4)
        #expect(names["a"]?.hasSuffix(" 1") == true && names["b"]?.hasSuffix(" 2") == true)
        #expect(names["c"]?.hasPrefix("Germany · ") == true)
        #expect(names["d"]?.contains("Netherlands") == false)
    }

    @Test func aCountrysServersAreToldApart() {
        var r = [route("a"), route("b"), route("c", rail: "hy2"), route("d")]
        (r[0].server, r[1].server, r[2].server, r[3].server, r[3].cdn) = ("ams1", "ams3", "ams3", "ams1", true)
        let names = RouteCheck.titles(r, locale: Locale(identifier: "en"))
        // The number is the server's, the same whatever the protocol.
        #expect(names == ["a": "Netherlands 1 · Reality", "b": "Netherlands 2 · Reality", "c": "Netherlands 2 · Hysteria 2", "d": "Netherlands 1 · Reality · CDN"])
    }

    /// The live catalogue holds hundreds of addresses (377 on 21.12.2026): asked one by one they would take minutes, and
    /// a filter would take the phone for a scanner.
    @Test func theAddressesOfOneWayAreOneRoute() throws {
        func card(_ name: String, rail: String, group: String, door: String = "", network: String = "", white: Bool = false) throws -> Way {
            var c = try #require(Way(link: "vless://11111111-1111-1111-1111-111111111111@192.0.2.1:443?security=tls&sni=example.com#\(name)"))
            (c.rail, c.group, c.exit, c.door, c.network, c.white) = (rail, group, "NL", door, network, white)
            return c
        }
        var cards: [Way] = []
        for i in 0..<30 {
            cards.append(try card("r\(i)", rail: "reality", group: "one"))
            cards.append(try card("h\(i)", rail: "reality", group: "two"))
            cards.append(try card("x\(i)", rail: "xhttp", group: "one"))
            cards.append(try card("c\(i)", rail: "xhttp", group: "one", door: "cdnv@\(i)", network: "cell", white: true))
        }
        cards.append(try card("bond", rail: "kilbond", group: "one", door: "kilbond@main"))
        let routes = RouteCheck.routes(cards)
        #expect(routes.map(\.cards.count) == [30, 30, 30, 30, 1])
        // At most two addresses of a route are asked, and not neighbours in the list.
        #expect(routes[0].picks.map(\.id) == ["r0", "r15"])
        #expect(routes[4].picks.map(\.id) == ["bond"])
        #expect(routes.map { RouteCheck.waiting($0).cdn } == [false, false, false, true, false])
    }

    /// The check keeps the tunnel's own rules (`Pilot.gated`) and says how many routes it left out.
    @Test func theCheckAsksWhatTheTunnelWouldUseHere() throws {
        func card(_ name: String, rail: String = "reality", door: String = "", network: String = "") throws -> Way {
            var c = try #require(Way(link: "vless://11111111-1111-1111-1111-111111111111@192.0.2.1:443?security=tls&sni=example.com#\(name)"))
            (c.rail, c.group, c.exit, c.door, c.network) = (rail, name, "NL", door, network)
            return c
        }
        func ids(_ routes: [CheckRoute]) -> [String] { routes.flatMap { $0.cards.map(\.id) } }
        let plain = try card("plain"), paid = try card("paid", rail: "xhttp", door: "cdnv"), bond = try card("bond", rail: "kilbond")
        let zone = try card("zone", rail: "xhttp", door: "ycdn"), cell = try card("cell", network: "cell")
        // Off mobile data the paid ways in stay out, and the one for closed networks waits.
        var parts = RouteCheck.split([plain, paid, bond, zone, cell], mobile: false)
        #expect(ids(parts.here) == ["plain"] && ids(parts.elsewhere) == ["zone", "cell"])
        // On mobile data only the one for closed networks waits.
        parts = RouteCheck.split([plain, paid, bond, zone, cell], mobile: true)
        #expect(ids(parts.here) == ["plain", "paid", "bond", "cell"] && ids(parts.elsewhere) == ["zone"])
        // Never nothing: a list of one kind is asked whatever it is.
        #expect(ids(RouteCheck.split([paid], mobile: false).here) == ["paid"])
        #expect(ids(RouteCheck.split([zone], mobile: true).here) == ["zone"])
        #expect(ids(RouteCheck.split([cell], mobile: false).here) == ["cell"])
    }

    @Test func aRouteThatNeverGotItsTurnIsNotAFailure() {
        var held = RouteResult(id: "a", rail: "reality", exit: "NL")
        held.giveUp(turn: 0)
        #expect(held.done && held.unasked && !held.ok)
        // The second address was held back, the first was asked and said nothing: that is a result.
        var second = RouteResult(id: "b", rail: "reality", exit: "NL")
        second.take(.init(), last: false)
        second.giveUp(turn: 1)
        #expect(second.done && !second.unasked)
        let s = RouteCheck.status(of: [held, second])
        #expect(s.paths.map(\.receipts) == [0, 1] && s.paths.map(\.tripped) == ["", "timeout"])
    }

    @Test func theBetterOfTwoAddressesIsTheRoutes() {
        var r = RouteResult(id: "a", rail: "reality", exit: "NL")
        r.take(.init(bytes: 100_000, ms: 900, firstByteMs: 80), last: false)
        #expect(!r.done && !r.ok && r.bytes == 100_000)
        // The second address brought less: what the first one did still counts.
        r.take(.init(bytes: 10, ms: 50, firstByteMs: 40), last: true)
        #expect(r.done && !r.ok && r.bytes == 100_000 && r.ms == 900)
        r.take(.init(bytes: 262_144, ms: 700, firstByteMs: 60, whole: true), last: true)
        #expect(r.ok && r.bytes == 262_144 && r.ms == 700)
    }

    @Test func everyRouteOfTheGuestListIsAskedFromOrden() {
        #expect(RouteCheck.guestURLs.first == "https://viporden.online/api/guest")
        #expect(RouteCheck.guestURLs.allSatisfy { $0.hasSuffix("/guest") })
    }

    @MainActor @Test func aCheckEndsWithItsNetwork() {
        let check = RouteCheck()
        check.moved(to: "wifi:10.0.0.1")
        check.start(saved: "")
        #expect(check.working)
        // No network left: the routes are not to blame, so there is no result to show.
        check.moved(to: nil)
        #expect(check.phase == .offline && check.results.isEmpty)
        check.moved(to: "wifi:10.0.0.1")
        #expect(check.phase == .idle)
        // Another network, met after the screen was closed and opened again.
        check.start(saved: "")
        check.moved(to: "cell")
        #expect(check.phase == .idle)
        check.start(saved: "")
        check.moved(to: "cell")
        #expect(check.working)
        check.forget()
    }

    @Test func theAddressIsReadFromTheTrace() {
        #expect(Addresses.read("fl=1\nip=203.0.113.7\nts=1\nloc=NL\nwarp=off\n") == .init(ip: "203.0.113.7", country: "NL"))
        #expect(Addresses.read("ip=2001:db8::1\nloc=XX") == .init(ip: "2001:db8::1", country: ""))
        // A login page of a hotel's Wi-Fi is no address.
        #expect(Addresses.read("<html>ip=here</html>") == nil)
        #expect(Addresses.read("ip=<b>1</b>\nloc=NL") == nil)
        #expect(Addresses.read("") == nil)
    }
}
