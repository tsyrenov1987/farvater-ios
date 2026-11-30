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

    /// Where the transaction goes, in order: Orden's two plain doors, which Russia does not cut by name, then the
    /// server's own name.
    nonisolated static let redeemURLs = [
        OrdenMirror.plainDoor + "/apple/redeem", OrdenMirror.spareDoor + "/apple/redeem", "https://api.ordenclub.org/apple/redeem",
    ]

    enum Problem: Equatable {
        /// Orden's server could not be reached, or did not take the transaction yet: StoreKit hands it again.
        case server
        /// The purchase waits for someone's approval (Ask to Buy) or for the bank.
        case pending
    }

    /// The products, the cheaper first.
    private(set) var products: [Product] = []
    private(set) var busy = false
    /// The App Store didn't answer when asked for the products.
    private(set) var unavailable = false
    private(set) var problem: Problem?
    /// The code the server handed back last, shown when signing in with it failed.
    private(set) var lastCode: String?
    /// Whether this Apple ID holds a running subscription of the app.
    private(set) var subscribed = false

    /// Signs in with a code the server handed back; true when the app took it.
    var onCode: ((String) async -> Bool)?
    /// The code the person already uses: a purchase extends it instead of opening a new one.
    var currentCode: () -> String? = { nil }

    private var updates: Task<Void, Never>?

    init() {
        // Renewals, purchases made on another device, Ask to Buy approvals, and at launch every transaction not yet
        // finished: one the server didn't take before is sent again.
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                await self?.take(result)
            }
        }
        Task {
            await loadProducts()
            await refreshSubscribed()
        }
    }

    func loadProducts() async {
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
        switch try? await product.purchase() {
        case .success(let result): await take(result)
        case .pending: problem = .pending
        default: break
        }
    }

    /// Asks the App Store for this Apple ID's purchases and signs in with the code of the running subscription, on a
    /// new phone or after the app was deleted.
    func restore() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        problem = nil
        try? await AppStore.sync()
        for await result in Transaction.currentEntitlements {
            if case .verified(let t) = result, Self.productIDs.contains(t.productID), t.revocationDate == nil {
                await take(result)
                break
            }
        }
        await refreshSubscribed()
    }

    private func take(_ result: VerificationResult<Transaction>) async {
        guard case .verified(let t) = result else { return }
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
        guard let code = await Self.redeem(jws: result.jwsRepresentation, code: currentCode()) else {
            // Not finished: StoreKit hands it again at the next launch.
            problem = .server
            return
        }
        lastCode = code
        problem = nil
        await t.finish()
        if await onCode?(code) == true { lastCode = nil }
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
    nonisolated static func redeem(jws: String, code: String?) async -> String? {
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
            if let code = redeemed(status: status, body: reply) { return code }
            // The server read the transaction and said no: every door is the same server.
            if status == 400 || status == 403 { return nil }
        }
        return nil
    }

    /// The code in the server's answer: `{"ok":true,"code":"ORDEN-…"}` with status 200.
    nonisolated static func redeemed(status: Int, body: Data) -> String? {
        guard status == 200 else { return nil }
        let o = JSONObject(data: body)
        let code = o.string("code")
        return o.bool("ok") && code.hasPrefix("ORDEN-") ? code : nil
    }
}
