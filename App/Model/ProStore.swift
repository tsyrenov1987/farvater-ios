import Foundation
import Observation
import StoreKit
import WidgetKit

/// Farvater Pro: a one-time in-app purchase (StoreKit 2). Nothing in the app is sold or unlocked any other way.
@MainActor
@Observable
final class ProStore {
    nonisolated static let productID = "app.farvater.pro"

    private(set) var product: Product?
    private(set) var isPro = false
    /// The purchases on this device were read at least once, so `isPro` false is an answer, not a default.
    private(set) var checked = false
    private(set) var busy = false
    /// The App Store didn't answer when asked for the product.
    private(set) var unavailable = false

    private var updates: Task<Void, Never>?
    /// The first read of the purchases on this device.
    private var firstCheck: Task<Void, Never>?

    init() {
        updates = Task { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let t) = result { await t.finish() }
                await self?.refresh()
            }
        }
        let first = Task { await refresh() }
        firstCheck = first
        Task {
            await first.value
            await loadProduct()
        }
    }

    /// Returns once the purchases were read: connecting earlier would save a Pro person's rules and catalogues
    /// as if Pro were absent.
    func ready() async {
        await firstCheck?.value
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
        isPro = await Self.owned()
        checked = true
        if WidgetShared.pro != isPro {
            WidgetShared.pro = isPro
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetShared.kind)
        }
    }

    /// Whether this device holds Pro, straight from StoreKit: the Shortcuts actions ask it too.
    nonisolated static func owned() async -> Bool {
        #if DEBUG
            if let forced = DebugHooks.forcedPro { return forced }
        #endif
        for await result in Transaction.currentEntitlements {
            if case .verified(let t) = result, t.productID == productID, t.revocationDate == nil { return true }
        }
        return false
    }

    /// Pro is known to be absent (never bought, or refunded): what it switched on has to go.
    var lapsed: Bool { checked && !isPro }
}
