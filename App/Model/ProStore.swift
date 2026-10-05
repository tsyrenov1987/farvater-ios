import Foundation
import Observation
import StoreKit

/// Farvater Pro: a one-time in-app purchase (StoreKit 2). Nothing in the app is sold or unlocked any other way.
@MainActor
@Observable
final class ProStore {
    static let productID = "app.farvater.pro"

    private(set) var product: Product?
    private(set) var isPro = false
    private(set) var busy = false
    /// The App Store didn't answer when asked for the product.
    private(set) var unavailable = false

    private var updates: Task<Void, Never>?

    init() {
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let t) = result { await t.finish() }
                await self?.refresh()
            }
        }
        Task {
            await refresh()
            await loadProduct()
        }
    }

    func loadProduct() async {
        do {
            product = try await Product.products(for: [Self.productID]).first
            unavailable = product == nil
        } catch {
            unavailable = true
        }
    }

    func buy() async {
        guard let product, !busy else { return }
        busy = true
        defer { busy = false }
        if case .success(.verified(let t)) = try? await product.purchase() {
            await t.finish()
        }
        await refresh()
    }

    func restore() async {
        busy = true
        defer { busy = false }
        try? await AppStore.sync()
        await refresh()
    }

    private func refresh() async {
        var owned = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let t) = result, t.productID == Self.productID, t.revocationDate == nil { owned = true }
        }
        isPro = owned
    }
}
