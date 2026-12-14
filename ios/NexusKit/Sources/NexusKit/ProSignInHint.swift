import Foundation

/// Double-payment hint (ADS-1-FIX2, owner 2026-12-14). Pro belongs only to the Nexus account; a StoreKit
/// subscription on this Apple ID does nothing until the user signs in. When signed out with such a
/// subscription, the Pro offer says so instead of the plain "sign in to get Pro".
public enum ProSignInHint {
    /// `hasLocalPro`: `Transaction.currentEntitlements` has a verified, unrevoked Pro subscription
    /// (`PurchaseCoordinator.hasLocalProEntitlement`).
    public static func showsExistingSubscription(isSignedIn: Bool, hasLocalPro: Bool) -> Bool {
        !isSignedIn && hasLocalPro
    }
}
