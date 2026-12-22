#if ORDEN_CODE
    import Engine
    import Foundation
    import Network
    import Observation

    /// One way to Orden's network: one protocol to one server, straight or through a CDN. The catalogue holds up to
    /// dozens of addresses of each, hundreds in all; the app never asks them all at once, as a filter would take a
    /// phone that does for a scanner (`Handshakes`).
    struct CheckRoute: Equatable {
        let id: String
        /// The kind of network it is meant for, "cell" or "wifi"; "" for any.
        let network: String
        var cards: [Engine.PathCard]

        /// The addresses the check tries, one after another: the first, and one from the middle, which differs more.
        var picks: [Engine.PathCard] { cards.count > 1 ? [cards[0], cards[cards.count / 2]] : cards }
    }

    /// What one route brought on this network: 256 KB asked through it, and how much of it arrived.
    struct RouteResult: Identifiable, Equatable {
        let id: String
        let rail: String
        /// The exit's country code; "" when the catalogue does not say.
        let exit: String
        /// The server's name in the catalogue, to tell servers of one country apart; "" when it does not say.
        var server = ""
        /// The way in leads through a CDN.
        var cdn = false
        var bytes = 0
        var ms: Int64 = 0
        var firstByteMs: Int64 = 0
        /// The route has answered, failed or run out of its time.
        var done = false
        /// Every byte arrived.
        var ok = false
        /// The engine's pace never let a handshake to it out: nothing was asked, so nothing is known.
        var unasked = false
    }

    /// The check before the sign-in and the purchase: 256 KB is asked over each of Orden's routes, in the app's own
    /// process. No VPN is configured or started, and the server is asked with no account and no device ID.
    @MainActor
    @Observable
    final class RouteCheck {
        enum Phase: Equatable {
            case idle, loading, running, done
            /// The server gave no routes to check. It says nothing about the network.
            case unavailable
            /// The phone has no network: nothing was asked.
            case offline
        }

        enum Net: Equatable { case wifi, mobile, other }

        private(set) var phase = Phase.idle
        private(set) var results: [RouteResult] = []
        /// Every route of the list, asked here or not.
        private var listed = 0
        /// Routes meant for another kind of network, left out here.
        var leftOut: Int { max(0, listed - results.count) }
        private(set) var net = Net.other
        private(set) var checkedAt: Date?

        private var job: Task<Void, Never>?
        /// The network last seen here (`NetworkKey`). Kept between the screen's visits: it may change while another is open.
        private var place: String?

        var working: Bool { phase == .loading || phase == .running }
        var finished: Int { results.count { $0.done } }
        var delivered: Int { results.count { $0.ok } }
        /// The routes that were asked: what the result counts. One the pace held back says nothing.
        var asked: Int { results.count { !$0.unasked } }
        /// The quickest of the routes that brought everything.
        var best: RouteResult? { Self.best(of: results) }
        /// The check as the compass draws a core: one ray per route, as long as what arrived.
        var status: CoreStatus { Self.status(of: results) }

        nonisolated static let size = 262_144
        /// A route is given up when nothing has come for `quiet` seconds, or at `limit` whatever comes: a slow network
        /// is no reason to call a route silent.
        nonisolated static let quiet: TimeInterval = 10
        nonisolated static let limit: TimeInterval = 30
        nonisolated static let atOnce = 4
        /// How long a route waits for the engine's pace to let its handshake out.
        nonisolated static let patience: Duration = .seconds(60)

        /// The routes come from Orden's guest catalogue, so the answer is about the network and not about an account.
        /// `saved`: the signed-in person's own copy, for a network where Orden's server does not answer.
        func start(saved: String? = nil) {
            guard !working else { return }
            phase = .loading
            results = []
            listed = 0
            checkedAt = nil
            job = Task { [weak self] in await self?.run(saved: saved) }
        }

        func stop() {
            guard working else { return }
            job?.cancel()
            job = nil
            phase = .idle
            results = []
        }

        /// The network changed: what was measured is not about here any more.
        func forget() {
            job?.cancel()
            job = nil
            phase = .idle
            results = []
            listed = 0
            checkedAt = nil
        }

        /// Follows the phone's network while the check's screen is open: drops a result that is about another one, and
        /// ends a check whose network went away, which says nothing about the routes.
        func watch() async {
            let monitor = NWPathMonitor()
            defer { monitor.cancel() }
            for await path in monitor.pathUpdates(on: .global(qos: .utility)) {
                moved(to: path.networkKey)
            }
        }

        /// The phone is on the network `key` now; nil: on none.
        func moved(to key: String?) {
            guard let key else {
                if working {
                    forget()
                    phase = .offline
                }
                return
            }
            if phase == .offline { phase = .idle }
            guard let was = place else {
                place = key
                return
            }
            guard let new = NetworkKey.change(from: was, to: key) else { return }
            place = new
            // The same Wi-Fi told more fully, with its gateways, is no other network.
            if was == "wifi" && new.hasPrefix("wifi:") { return }
            forget()
        }

        private func run(saved: String?) async {
            guard let net = await Self.network() else {
                if !Task.isCancelled { phase = .offline }
                return
            }
            self.net = net
            var listing = await Self.guestListing()
            if listing == nil, let saved { listing = try? Core.parse(saved) }
            guard !Task.isCancelled else { return }
            guard let listing, !listing.cards.isEmpty else {
                phase = .unavailable
                return
            }
            let proof = listing.proofs.first { $0.lowercased().hasPrefix("https://") } ?? Core.defaultProof
            let (here, elsewhere) = Self.split(listing.cards, mobile: net == .mobile)
            listed = Self.routes(listing.cards).count
            phase = .running
            await ask(here, proof: proof)
            // With nothing delivered the VPN takes the routes it kept for such a network, and so does the check.
            if delivered == 0, !elsewhere.isEmpty, !Task.isCancelled { await ask(elsewhere, proof: proof) }
            guard !Task.isCancelled else { return }
            checkedAt = Date()
            phase = .done
        }

        /// Asks every route once, then those that did not bring everything at another of their addresses. A route whose
        /// handshake the engine's pace holds back gives its slot to the next and comes round again, for `patience`
        /// at the most.
        private func ask(_ routes: [CheckRoute], proof: String) async {
            results += routes.map(Self.waiting)
            var queue = routes.map { (route: $0, turn: 0) }[...]
            var heldSince: [String: ContinuousClock.Instant] = [:]
            await withTaskGroup(of: (CheckRoute, Int, Carried?).self) { group in
                var running = 0
                while running > 0 || !queue.isEmpty {
                    while running < Self.atOnce, let next = queue.popFirst() {
                        running += 1
                        let again = heldSince[next.route.id] != nil
                        group.addTask {
                            // Held back a moment ago: at once it would be held back again.
                            if again { try? await Task.sleep(for: .seconds(1)) }
                            return (next.route, next.turn, await Self.measure(next.route.picks[next.turn], proof: proof))
                        }
                    }
                    guard let (route, turn, carried) = await group.next(), !Task.isCancelled else { break }
                    running -= 1
                    guard let i = results.firstIndex(where: { $0.id == route.id }) else { continue }
                    guard let carried else {
                        let since = heldSince[route.id] ?? .now
                        heldSince[route.id] = since
                        if ContinuousClock.now - since < Self.patience { queue.append((route, turn)) } else { results[i].giveUp(turn: turn) }
                        continue
                    }
                    heldSince[route.id] = nil
                    let last = carried.whole || turn + 1 >= route.picks.count
                    results[i].take(carried, last: last)
                    if !last { queue.append((route, turn + 1)) }
                }
                group.cancelAll()
            }
        }

        /// The catalogue's cards as routes, in the catalogue's order.
        nonisolated static func routes(_ cards: [Engine.PathCard]) -> [CheckRoute] {
            var order: [String] = []
            var by: [String: CheckRoute] = [:]
            for c in cards {
                let id = [c.exit, c.group, c.rail, String(c.door.prefix { $0 != "@" }), c.white ? "white" : "", c.network].joined(separator: "|")
                if by[id] == nil { order.append(id) }
                by[id, default: CheckRoute(id: id, network: c.network, cards: [])].cards.append(c)
            }
            return order.compactMap { by[$0] }
        }

        /// The routes to ask first on this kind of network, and those to ask when none of the first delivered. The rules
        /// are the tunnel's own (`Pilot.gated`): the ways in kept for networks that let nothing else through wait for
        /// one, and those paid by the byte are for mobile data, so on Wi-Fi they are asked only when the catalogue has
        /// nothing else.
        nonisolated static func split(_ cards: [Engine.PathCard], mobile: Bool) -> (here: [CheckRoute], elsewhere: [CheckRoute]) {
            let open = cards.filter { mobile ? $0.network != "wifi" : $0.network != "cell" }
            let kept = Engine.Pilot.gated(cards, cellular: mobile, zone: false)
            let never = Engine.Pilot.gated(cards, cellular: mobile, zone: true)
            let first = open.filter { !kept.contains($0.id) }
            let rest = cards.filter { !never.contains($0.id) }
            guard !first.isEmpty else { return (routes(rest), []) }
            let here = routes(first)
            let asked = Set(here.map(\.id))
            return (here, routes(rest).filter { !asked.contains($0.id) })
        }

        /// The ways in that are a CDN's. Any other named one is Orden's own.
        nonisolated static let cdnDoors: Set<Substring> = ["cdnv", "ycdn"]

        nonisolated static func waiting(_ route: CheckRoute) -> RouteResult {
            let c = route.cards[0]
            return RouteResult(id: route.id, rail: c.rail, exit: c.exit, server: c.group, cdn: cdnDoors.contains(c.door.prefix { $0 != "@" }))
        }

        // MARK: Asking

        nonisolated static var guestURLs: [String] {
            [OrdenMirror.plainDoor, OrdenMirror.spareDoor, "https://api.ordenclub.org"].map { $0 + "/guest" }
        }

        nonisolated private static func guestListing() async -> Listing? {
            for address in guestURLs {
                if Task.isCancelled { return nil }
                if let reply = try? await Subscription.fetch(address, device: Device(), timeout: 7) { return reply.listing }
            }
            return nil
        }

        /// What one address brought.
        struct Carried: Sendable {
            var bytes = 0
            var ms: Int64 = 0
            var firstByteMs: Int64 = 0
            var whole = false
        }

        /// Asks for the 256 KB through one address. nil: the engine's own pace held the handshake back and nothing was
        /// sent, which says nothing about the network.
        nonisolated private static func measure(_ card: Engine.PathCard, proof: String) async -> Carried? {
            guard let route = card.route() else { return Carried() }
            // The route is this measurement's alone: its connections, and a dial still under way, end with it.
            defer { route.close() }
            return await withTaskCancellationHandler { await carry(route, proof: proof) } onCancel: { route.close() }
        }

        nonisolated private static func carry(_ route: Engine.Route, proof: String) async -> Carried? {
            let meter = ByteMeter()
            var ask = Web.Ask()
            ask.fields = [("user-agent", "farvater-probe/0.1"), ("range", "bytes=0-\(size - 1)")]
            (ask.route, ask.limit, ask.keep, ask.timeout) = (route, size, false, limit)
            ask.progress = { meter.note($0) }
            let request = ask
            // Whichever is first. A dial that hangs is not waited for: closing the route ends it.
            let (answers, post) = AsyncStream.makeStream(of: Result<Web.Reply, any Error>.self)
            let work = Task {
                do { post.yield(.success(try await Web.get(proof, request))) } catch { post.yield(.failure(error)) }
            }
            let watch = Task {
                while meter.sinceLast < quiet { try await Task.sleep(for: .milliseconds(250)) }
                post.yield(.failure(EngineError.timeout))
            }
            defer { work.cancel(); watch.cancel() }
            var first = answers.makeAsyncIterator()
            let answer = await first.next()
            var got = Carried(bytes: min(meter.bytes, size), ms: meter.elapsed, firstByteMs: meter.firstByteMs)
            switch answer {
            case .success(let reply):
                // A refusal's page is bytes too, but not the ones asked for.
                got.bytes = reply.ok ? min(max(got.bytes, reply.received), size) : 0
                got.whole = reply.ok && (reply.whole || reply.received >= size)
            case .failure(let error):
                if error as? EngineError == .paced { return nil }
            case nil: break
            }
            return got
        }

        /// The network the phone is on, nil with none.
        nonisolated private static func network() async -> Net? {
            let monitor = NWPathMonitor()
            defer { monitor.cancel() }
            for await path in monitor.pathUpdates(on: .global(qos: .userInitiated)) {
                guard path.status == .satisfied else { return nil }
                if path.usesInterfaceType(.wifi) { return .wifi }
                return path.usesInterfaceType(.cellular) ? .mobile : .other
            }
            return nil
        }

        // MARK: Reading the results

        nonisolated static func best(of results: [RouteResult]) -> RouteResult? {
            results.filter(\.ok).min { $0.ms < $1.ms }
        }

        /// The routes as the list shows them: what arrived whole first, the quicker above, then by what arrived.
        nonisolated static func sorted(_ results: [RouteResult]) -> [RouteResult] {
            results.enumerated().sorted { a, b in
                let (x, y) = (a.element, b.element)
                if x.ok != y.ok { return x.ok }
                if x.ok, x.ms != y.ms { return x.ms < y.ms }
                if !x.ok, x.bytes != y.bytes { return x.bytes > y.bytes }
                return a.offset < b.offset
            }.map(\.element)
        }

        nonisolated static func status(of results: [RouteResult]) -> CoreStatus {
            var s = CoreStatus.empty
            s.leader = best(of: results)?.id ?? ""
            s.paths = results.map { r in
                var p = PathState()
                (p.id, p.rail, p.server) = (r.id, r.rail, r.id)
                p.leader = r.id == s.leader
                p.receipts = r.done && !r.unasked ? 1 : 0
                p.delivMean = Double(r.bytes) / Double(size)
                p.served = r.ok ? 1 : 0
                p.p90FirstByteMs = r.firstByteMs
                p.downBytes = Int64(r.bytes)
                if r.done && r.bytes == 0 && !r.unasked { p.tripped = "timeout" }
                return p
            }
            return s
        }
    }

    extension RouteResult {
        /// Takes what one more address brought: the better of the turns is what the route is worth.
        mutating func take(_ c: RouteCheck.Carried, last: Bool) {
            if c.whole || c.bytes > bytes { (bytes, ms, firstByteMs) = (c.bytes, c.ms, c.firstByteMs) }
            ok = c.whole
            done = last
        }

        /// The pace let no handshake out in time. An address asked before that still counts.
        mutating func giveUp(turn: Int) {
            unasked = turn == 0
            done = true
        }
    }

    /// Counts a download's bytes and its clock from the engine's own threads.
    private final class ByteMeter: @unchecked Sendable {
        private let lock = NSLock()
        private let began = ContinuousClock.now
        private var count = 0
        private var first: Int64 = 0
        private var last: Int64 = 0

        func note(_ total: Int) {
            lock.withLock {
                guard total > count else { return }
                last = elapsed
                if count == 0 { first = last }
                count = total
            }
        }

        var bytes: Int { lock.withLock { count } }
        var firstByteMs: Int64 { lock.withLock { first } }
        /// Seconds since the last bytes came, or since the start when none has.
        var sinceLast: TimeInterval { lock.withLock { Double(elapsed - last) / 1000 } }
        var elapsed: Int64 {
            let d = (ContinuousClock.now - began).components
            return d.seconds * 1000 + d.attoseconds / 1_000_000_000_000_000
        }
    }

    extension NWPathMonitor {
        func pathUpdates(on queue: DispatchQueue) -> AsyncStream<NWPath> {
            AsyncStream { out in
                pathUpdateHandler = { out.yield($0) }
                start(queue: queue)
            }
        }
    }

    extension NWPath {
        /// The network as the app names it; nil with none.
        var networkKey: String? {
            status != .satisfied ? nil : NetworkKey.of(
                wifi: usesInterfaceType(.wifi), cellular: usesInterfaceType(.cellular), wired: usesInterfaceType(.wiredEthernet),
                gateways: gateways.map { "\($0)" })
        }
    }
#endif
