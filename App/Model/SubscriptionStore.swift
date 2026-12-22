import Foundation
import Observation
import StoreKit

/// Farvater One's subscription, sold in the app (StoreKit 2): a month or a year of access to Orden's network. The App
/// Store's signed transaction goes to Orden's server (`/apple/redeem`), which checks Apple's signature and answers with
/// the access code it opened or extended; the app then signs in with that code like with one typed in. Renewals reach
/// the server from the App Store directly, so the code keeps working while the app is closed.
@MainActor
@Observable
final class SubscriptionStore {
    nonisolated static let productIDs = ["app.farvater.one.month", "app.farvater.one.year"]

    /// Where the transaction goes, in order: Orden's plain door, its site's Russian address, then the server's own name.
    /// The spare door is a CDN that takes no POST.
    nonisolated static let redeemURLs = [
        OrdenMirror.plainDoor + "/apple/redeem", "https://myorden.ru/api/apple/redeem", "https://api.ordenclub.org/apple/redeem",
    ]

    enum Problem: Equatable {
        /// Orden's server could not be reached, or did not take the transaction yet: StoreKit hands it again.
        case server
        /// The purchase waits for someone's approval (Ask to Buy) or for the bank.
        case pending
        /// The App Store itself failed the purchase: nothing was bought.
        case store
        /// The purchase went through, but its receipt did not check out on this phone: the money may be gone.
        case unverified
        /// The App Store did not answer when asked for the purchases.
        case unavailable
        /// Restore found no running subscription under this Apple ID.
        case nothing
    }

    /// The products, the cheaper first.
    private(set) var products: [Product] = []
    private(set) var busy = false
    /// The app is signing in with the code of a payment.
    private(set) var entering = false
    /// The App Store didn't answer when asked for the products.
    private(set) var unavailable = false
    private(set) var problem: Problem?
    /// The code the server handed back last, shown when signing in with it failed: it is paid for, so kept until then.
    private(set) var lastCode = UserDefaults.standard.string(forKey: codeKey) {
        didSet { UserDefaults.standard.set(lastCode, forKey: Self.codeKey) }
    }
    private static let codeKey = "subscription.code"
    /// Whether this Apple ID holds a running subscription of the app.
    private(set) var subscribed = false

    /// Signs in with a code the server handed back; true when the app took it. `fresh`: Orden's servers learn it with
    /// their next sync, and until then a connection may fail. `asked`: the person bought or restored it; otherwise the
    /// subscription renewed by itself or was bought elsewhere. `before`: the link the person was in with when the server
    /// was asked.
    var onCode: ((_ code: String, _ fresh: Bool, _ asked: Bool, _ before: String?) async -> Bool)?
    /// The code the person already uses: a purchase extends it instead of opening a new one.
    var currentCode: () -> String? = { nil }
    /// The link of that code's catalogue.
    var currentLink: () -> String? = { nil }

    /// When the person deleted the account here; nil once they are in again (see `skips`).
    private static let erasedKey = "subscription.erased"
    private var erasedAt: Date? {
        get { UserDefaults.standard.object(forKey: Self.erasedKey) as? Date }
        set { UserDefaults.standard.set(newValue, forKey: Self.erasedKey) }
    }
    /// Counts the deletions, so that one made while the server answers a purchase is noticed.
    private var deletions = 0

    /// The random numbers of the purchases begun here whose code has not come yet, one number each. StoreKit gives it
    /// back with the transaction, so a purchase that comes later (a parent's approval, the app's end in between) is told
    /// from one made elsewhere. Used once: one made in the App Store's settings carries the number of the one before.
    private var begun: [String] {
        get { UserDefaults.standard.stringArray(forKey: "subscription.begun") ?? [] }
        set { UserDefaults.standard.set(Array(newValue.suffix(32)), forKey: "subscription.begun") }
    }

    /// Whether a transaction StoreKit handed over by itself is left alone. After the account was deleted a renewal opens
    /// no new account and signs nobody in: the subscription itself can only be cancelled in Settings. A purchase made
    /// since then, in the App Store's settings or cut short by the app's end, is the person's own wish, and so is
    /// everything once a code is in.
    nonisolated static func skips(renewal: Bool, made: Date, erasedAt: Date?, signedIn: Bool) -> Bool {
        guard let erasedAt, !signedIn else { return false }
        return renewal || made <= erasedAt
    }

    /// Whether what came for `source` after a payment ends the asking. A refusal for good does too, except in the first
    /// minutes, when the servers may not know of the payment yet; one at its month's or day's limit works again.
    nonisolated static func settled(_ source: String, _ f: Fetched, justPaid: Bool) -> Bool {
        f.ok || (!justPaid && OrdenMirror.ended(source, f.error))
    }

    /// The catalogue of a `code` the server handed back when the app should sign in with it; nil: all stays as it is.
    /// `before` is the link the person was in with when the server was asked, `current` the one now.
    static func accepted(
        _ code: String, asked: Bool, before: String?, current: () -> String?, fetch: (String) async -> Fetched
    ) async -> Fetched? {
        let f = await fetch(code)
        guard f.ok, f.paths > 0 else { return nil }
        // The month renewed by itself is no wish to leave another code the person is in with, unless that one is over.
        if !asked, let mine = before, mine != f.source {
            guard OrdenMirror.ended(mine, await fetch(mine).error) else { return nil }
        }
        // Meanwhile the person entered another code or deleted the account: that stands.
        let now = current()
        return now == before || now == f.source ? f : nil
    }

    /// How a transaction got here.
    private enum Origin { case bought, restored, handed }

    private var updates: Task<Void, Never>?

    init() {
        Task {
            await loadProducts()
            await refreshSubscribed()
        }
    }

    /// Takes what StoreKit hands over by itself: renewals, purchases made on another device, Ask to Buy approvals, and
    /// at launch every transaction not yet finished, so one the server didn't take before is sent again. Called once
    /// `currentCode` and `onCode` are set: before that a transaction would open a second code beside the person's own.
    func listen() {
        guard updates == nil else { return }
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                await self?.take(result, .handed)
            }
        }
    }

    /// The person is in with a code, typed or bought: a deletion before that says nothing about later renewals.
    func signedIn() {
        erasedAt = nil
        if lastCode == currentCode() { lastCode = nil }
    }

    /// The account was deleted: forget its code and what was said about it.
    func accountDeleted() {
        erasedAt = Date()
        deletions += 1
        begun = []
        lastCode = nil
        problem = nil
    }

    func loadProducts() async {
        unavailable = false
        do {
            products = try await Product.products(for: Self.productIDs).sorted { $0.price < $1.price }
            unavailable = products.isEmpty
        } catch {
            unavailable = true
        }
    }

    func buy(_ product: Product) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        problem = nil
        let mark = UUID()
        begun.append(mark.uuidString)
        do {
            switch try await product.purchase(options: [.appAccountToken(mark)]) {
            case .success(let result):
                erasedAt = nil
                await take(result, .bought)
                // Only one the server did not take comes again.
                if problem != .server { begun.removeAll { $0 == mark.uuidString } }
            case .pending:
                // The approval arrives later through `Transaction.updates`.
                problem = .pending
            case .userCancelled: begun.removeAll { $0 == mark.uuidString }
            @unknown default: break
            }
        } catch StoreKitError.userCancelled {
            // Closing the App Store's sheet is no failure.
            begun.removeAll { $0 == mark.uuidString }
        } catch {
            problem = .store
        }
    }

    /// Asks the App Store for this Apple ID's purchases and signs in with the code of the running subscription, on a
    /// new phone or after the app was deleted.
    func restore() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        problem = nil
        var answered = true
        do {
            try await AppStore.sync()
        } catch StoreKitError.userCancelled {
            return
        } catch {
            // What this device already knows of the purchases may still be enough.
            answered = false
        }
        var found = false, unread = false
        for await result in Transaction.currentEntitlements {
            if case .unverified(let t, _) = result, Self.productIDs.contains(t.productID) { unread = true }
            if case .verified(let t) = result, Self.productIDs.contains(t.productID), t.revocationDate == nil {
                found = true
                erasedAt = nil
                await take(result, .restored)
                break
            }
        }
        if !found { problem = unread ? .unverified : answered ? .nothing : .unavailable }
        await refreshSubscribed()
    }

    private func take(_ result: VerificationResult<Transaction>, _ origin: Origin) async {
        guard case .verified(let t) = result else {
            if origin != .handed { problem = .unverified }
            return
        }
        guard Self.productIDs.contains(t.productID) else {
            await t.finish()
            return
        }
        if t.revocationDate != nil {
            // Refunded: the server takes the days back on Apple's own notice.
            await t.finish()
            await refreshSubscribed()
            return
        }
        if origin == .handed,
            Self.skips(renewal: t.reason == .renewal, made: t.purchaseDate, erasedAt: erasedAt, signedIn: currentCode() != nil)
        {
            await t.finish()
            await refreshSubscribed()
            return
        }
        let (before, deletions) = (currentLink(), deletions)
        guard let (code, fresh) = await Self.redeem(jws: result.jwsRepresentation, code: currentCode()) else {
            // Not finished: StoreKit hands it again at the next launch.
            problem = .server
            return
        }
        if deletions != self.deletions {
            // The account was deleted while the server answered: that stands.
            await t.finish()
            return
        }
        entering = true
        defer { entering = false }
        lastCode = code
        problem = nil
        erasedAt = nil
        await t.finish()
        // One begun here is the person's wish also when it comes later; one made on another device replaces no code.
        let mark = t.appAccountToken?.uuidString
        let asked = origin != .handed || (t.reason == .purchase && begun.contains { $0 == mark })
        // A renewal carries the number too, and may come before the purchase itself.
        if t.reason == .purchase { begun.removeAll { $0 == mark } }
        if await onCode?(code, fresh, asked, before) == true { lastCode = nil }
        await refreshSubscribed()
    }

    private func refreshSubscribed() async {
        var on = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let t) = result, Self.productIDs.contains(t.productID), t.revocationDate == nil { on = true }
        }
        subscribed = on
    }

    /// Sends the signed transaction to Orden's server and returns the code it answers with; nil when no door answered,
    /// or the server refused the transaction.
    nonisolated static func redeem(jws: String, code: String?) async -> (code: String, fresh: Bool)? {
        var body: [String: Any] = ["jws": jws]
        if let code, !code.isEmpty { body["code"] = code }
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        for address in redeemURLs {
            guard let url = URL(string: address) else { continue }
            var ask = URLRequest(url: url, timeoutInterval: 15)
            ask.httpMethod = "POST"
            ask.setValue("application/json", forHTTPHeaderField: "Content-Type")
            ask.httpBody = data
            guard let (reply, response) = try? await URLSession.shared.data(for: ask),
                let status = (response as? HTTPURLResponse)?.statusCode
            else { continue }
            if let answer = redeemed(status: status, body: reply) { return answer }
            // The server read the transaction and said no: every door is the same server.
            if status == 400 || status == 403 { return nil }
        }
        return nil
    }

    /// The code in the server's answer: `{"ok":true,"code":"ORDEN-…","fresh":false}` with status 200.
    nonisolated static func redeemed(status: Int, body: Data) -> (code: String, fresh: Bool)? {
        guard status == 200 else { return nil }
        let o = JSONObject(data: body)
        let code = o.string("code")
        return o.bool("ok") && code.hasPrefix("ORDEN-") ? (code, o.bool("fresh")) : nil
    }
}
