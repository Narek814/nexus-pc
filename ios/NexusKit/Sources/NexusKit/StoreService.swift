import Foundation
#if canImport(StoreKit)
import StoreKit
#endif

// E7-4: StoreKit 2 behind a small interface so the purchase rules are testable without the App Store.
// Rules (docs/handoff E7-4):
// - Pro is shown only from the server answer (`appstore-verify`), never from local StoreKit data.
// - `finish()` only after the server accepted the transaction; an unverified transaction and an
//   `appstore.account_mismatch` one are finished at once (permanent; restore under the right account).
// - Pending (Ask to Buy, SCA) gives nothing; a cancelled purchase is silent.
// Transaction ids, the user id and receipts are never logged.

/// Subscription period from StoreKit (`subscription.subscriptionPeriod`).
public struct StorePeriod: Equatable, Sendable {
    public enum Unit: Equatable, Sendable { case day, week, month, year }
    public let unit: Unit
    public let value: Int

    public init(unit: Unit, value: Int) {
        self.unit = unit
        self.value = value
    }

    /// For a localized "1 month" / "1 месяц" text (`DateComponentsFormatter`).
    public var dateComponents: DateComponents {
        switch unit {
        case .day: return DateComponents(day: value)
        case .week: return DateComponents(weekOfMonth: value)
        case .month: return DateComponents(month: value)
        case .year: return DateComponents(year: value)
        }
    }
}

/// A Pro product as loaded from the App Store. Name, price and period come only from StoreKit.
public struct StoreProduct: Equatable, Sendable, Identifiable {
    public let product: ProProduct
    public let displayName: String
    public let displayPrice: String
    public let period: StorePeriod
    public var id: ProProduct { product }

    public init(product: ProProduct, displayName: String, displayPrice: String, period: StorePeriod) {
        self.product = product
        self.displayName = displayName
        self.displayPrice = displayPrice
        self.period = period
    }
}

/// A StoreKit transaction reduced to what the app needs. `finish` calls `Transaction.finish()`.
public struct StoreTransaction: Sendable {
    public let id: UInt64
    public let productID: String
    public let appAccountToken: UUID?
    public let isRevoked: Bool
    private let finishAction: @Sendable () async -> Void

    public init(id: UInt64, productID: String, appAccountToken: UUID?, isRevoked: Bool,
                finish: @escaping @Sendable () async -> Void) {
        self.id = id
        self.productID = productID
        self.appAccountToken = appAccountToken
        self.isRevoked = isRevoked
        self.finishAction = finish
    }

    public var product: ProProduct? { ProProduct(productID: productID) }

    public func finish() async { await finishAction() }
}

/// StoreKit's `VerificationResult<Transaction>`.
public enum StoreTransactionResult: Sendable {
    case verified(StoreTransaction)
    case unverified(StoreTransaction)
}

/// `Product.PurchaseResult`.
public enum StorePurchaseResult: Sendable {
    case success(StoreTransactionResult)
    case pending
    case userCancelled
}

public enum StoreServiceError: Error, Equatable, Sendable {
    /// The product is not available from the App Store (not loaded, not in the storefront).
    case productUnavailable
    /// StoreKit failed (network, App Store, purchase not allowed).
    case failed
}

/// StoreKit 2 operations used by the app. `StoreKitStoreService` is the real one; tests use a mock.
public protocol StoreService: Sendable {
    func loadProducts() async throws -> [StoreProduct]
    func purchase(_ product: ProProduct, appAccountToken: UUID) async throws -> StorePurchaseResult
    /// `AppStore.sync()`.
    func sync() async throws
    /// `Transaction.currentEntitlements`.
    func currentEntitlements() async -> [StoreTransactionResult]
    /// `Transaction.unfinished`.
    func unfinished() async -> [StoreTransactionResult]
    /// `Transaction.updates` for as long as the stream is consumed.
    func updates() -> AsyncStream<StoreTransactionResult>
}

/// What a purchase, an update or a restore ended with.
public enum PurchaseOutcome: Equatable, Sendable {
    /// The server answered: this is the account entitlement now (Pro or not).
    case entitlement(AppStoreEntitlement)
    /// Ask to Buy or extra confirmation: nothing is granted.
    case pending
    /// The user closed the App Store sheet: nothing is shown.
    case cancelled
    /// Restore found no App Store purchase of Pro.
    case nothingToRestore
    case failed(PurchaseFailure)
}

public enum PurchaseFailure: Equatable, Sendable {
    /// No Nexus account on this iPhone (or the session ended).
    case signInRequired
    /// StoreKit could not verify the transaction.
    case unverified
    /// `appstore.account_mismatch`: the subscription belongs to another Nexus account.
    case accountMismatch
    case offline
    case rateLimited(retryAfter: Int?)
    /// `appstore.unavailable` / StoreKit failure: try again later.
    case storeUnavailable
    case productUnavailable
    /// Any other server error (`bad.request`, `internal`).
    case server
}

/// Purchase, update and restore flows. No UI; the caller shows `PurchaseOutcome`.
public actor PurchaseCoordinator {
    private let store: any StoreService
    private let verifier: any AppStoreVerifying

    public init(store: any StoreService, verifier: any AppStoreVerifying) {
        self.store = store
        self.verifier = verifier
    }

    /// Buys `product` for the signed-in account. Signed out → `.signInRequired`, the App Store is not opened.
    public func purchase(_ product: ProProduct) async -> PurchaseOutcome {
        guard let userId = await verifier.accountUserId() else { return .failed(.signInRequired) }
        let result: StorePurchaseResult
        do {
            result = try await store.purchase(product, appAccountToken: userId)
        } catch StoreServiceError.productUnavailable {
            return .failed(.productUnavailable)
        } catch {
            return .failed(.storeUnavailable)
        }
        switch result {
        case .userCancelled: return .cancelled
        case .pending: return .pending
        case let .success(transaction): return await deliver(transaction)
        }
    }

    /// One transaction from `Transaction.updates` / `Transaction.unfinished`. `nil` for products that are not Pro
    /// (left as they are).
    public func handle(_ result: StoreTransactionResult) async -> PurchaseOutcome? {
        switch result {
        case let .verified(transaction), let .unverified(transaction):
            guard transaction.product != nil else { return nil }
        }
        return await deliver(result)
    }

    /// Transactions left unfinished by an earlier run (server not reached). Returns the last server answer.
    public func processUnfinished() async -> AppStoreEntitlement? {
        var last: AppStoreEntitlement?
        for result in await store.unfinished() {
            if case let .entitlement(entitlement)? = await handle(result) { last = entitlement }
        }
        return last
    }

    /// "Restore Purchases": `AppStore.sync()`, then every current Pro entitlement goes to the server.
    public func restore() async -> PurchaseOutcome {
        guard await verifier.accountUserId() != nil else { return .failed(.signInRequired) }
        do {
            try await store.sync()
        } catch {
            return .failed(.storeUnavailable)
        }
        var best: AppStoreEntitlement?
        var firstFailure: PurchaseFailure?
        var mismatch = false
        var found = false
        for result in await store.currentEntitlements() {
            guard let outcome = await handle(result) else { continue }
            found = true
            switch outcome {
            case let .entitlement(entitlement):
                if best == nil || entitlement.plan == .pro { best = entitlement }
            case .failed(.accountMismatch):
                mismatch = true
            case let .failed(failure):
                if firstFailure == nil { firstFailure = failure }
            default:
                break
            }
        }
        if let best, best.plan == .pro { return .entitlement(best) }
        if mismatch { return .failed(.accountMismatch) }
        if let firstFailure { return .failed(firstFailure) }
        if let best { return .entitlement(best) }
        return found ? .failed(.server) : .nothingToRestore
    }

    /// A local, verified, not revoked Pro transaction exists. Only a hint ("updating"), never Pro itself.
    public func hasLocalProEntitlement() async -> Bool {
        for result in await store.currentEntitlements() {
            if case let .verified(transaction) = result, transaction.product != nil, !transaction.isRevoked {
                return true
            }
        }
        return false
    }

    /// Server first, `finish()` only after its answer. Unverified → finished at once, nothing sent.
    private func deliver(_ result: StoreTransactionResult) async -> PurchaseOutcome {
        switch result {
        case let .unverified(transaction):
            await transaction.finish()
            return .failed(.unverified)
        case let .verified(transaction):
            do {
                let entitlement = try await verifier.verifyAppStoreTransaction(id: transaction.id)
                await transaction.finish()
                return .entitlement(entitlement)
            } catch AccountError.appStoreAccountMismatch {
                // Permanent: the purchase belongs to another account (restore there). Finished so it is not resent.
                // Invariant: Pro products are auto-renewable subscriptions only. Finishing one does not lose the
                // purchase (it stays in `currentEntitlements` for restore). Re-check before adding consumables or
                // non-consumables: finishing those here would lose them.
                await transaction.finish()
                return .failed(.accountMismatch)
            } catch {
                // Not finished: StoreKit gives it back via `Transaction.unfinished` / `updates` next time.
                return .failed(Self.failure(for: error))
            }
        }
    }

    static func failure(for error: Error) -> PurchaseFailure {
        switch error as? AccountError {
        case .appStoreAccountMismatch?: return .accountMismatch
        case .appStoreUnavailable?: return .storeUnavailable
        case .authRequired?: return .signInRequired
        case .offline?: return .offline
        case let .rateLimited(retryAfter)?: return .rateLimited(retryAfter: retryAfter)
        default: return .server
        }
    }
}

#if canImport(StoreKit)
/// The real StoreKit 2 implementation.
public struct StoreKitStoreService: StoreService {
    public init() {}

    public func loadProducts() async throws -> [StoreProduct] {
        let products: [Product]
        do {
            products = try await Product.products(for: ProProduct.allCases.map(\.productID))
        } catch {
            throw StoreServiceError.failed
        }
        let mapped = products.compactMap { product -> StoreProduct? in
            guard let id = ProProduct(productID: product.id), let subscription = product.subscription else { return nil }
            return StoreProduct(product: id, displayName: product.displayName, displayPrice: product.displayPrice,
                                period: Self.period(subscription.subscriptionPeriod))
        }
        return mapped.sorted { $0.product < $1.product }
    }

    public func purchase(_ product: ProProduct, appAccountToken: UUID) async throws -> StorePurchaseResult {
        let products: [Product]
        do {
            products = try await Product.products(for: [product.productID])
        } catch {
            throw StoreServiceError.failed
        }
        guard let storeProduct = products.first else { throw StoreServiceError.productUnavailable }
        let result: Product.PurchaseResult
        do {
            result = try await storeProduct.purchase(options: [.appAccountToken(appAccountToken)])
        } catch {
            throw StoreServiceError.failed
        }
        switch result {
        case let .success(verification): return .success(Self.wrap(verification))
        case .pending: return .pending
        case .userCancelled: return .userCancelled
        @unknown default: return .userCancelled
        }
    }

    public func sync() async throws {
        try await AppStore.sync()
    }

    public func currentEntitlements() async -> [StoreTransactionResult] {
        var results: [StoreTransactionResult] = []
        for await verification in Transaction.currentEntitlements { results.append(Self.wrap(verification)) }
        return results
    }

    public func unfinished() async -> [StoreTransactionResult] {
        var results: [StoreTransactionResult] = []
        for await verification in Transaction.unfinished { results.append(Self.wrap(verification)) }
        return results
    }

    public func updates() -> AsyncStream<StoreTransactionResult> {
        AsyncStream { continuation in
            let task = Task {
                for await verification in Transaction.updates {
                    continuation.yield(Self.wrap(verification))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func wrap(_ verification: VerificationResult<Transaction>) -> StoreTransactionResult {
        switch verification {
        case let .verified(transaction): return .verified(transaction.storeTransaction)
        case let .unverified(transaction, _): return .unverified(transaction.storeTransaction)
        }
    }

    static func period(_ period: Product.SubscriptionPeriod) -> StorePeriod {
        let unit: StorePeriod.Unit
        switch period.unit {
        case .day: unit = .day
        case .week: unit = .week
        case .month: unit = .month
        case .year: unit = .year
        @unknown default: unit = .month
        }
        return StorePeriod(unit: unit, value: period.value)
    }
}

private extension Transaction {
    var storeTransaction: StoreTransaction {
        let transaction = self
        return StoreTransaction(id: id, productID: productID, appAccountToken: appAccountToken,
                                isRevoked: revocationDate != nil) { await transaction.finish() }
    }
}
#endif
