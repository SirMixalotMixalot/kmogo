import StoreKit

/// Where this copy of Roam came from. Cheats are for demos and TestFlight only, since
/// App Review rejects hidden features in App Store builds.
enum BuildChannel {
    /// True for Xcode and TestFlight installs. False for App Store downloads, and also when
    /// the install can't be verified (offline first launch), so cheats fail closed.
    static func isPrerelease() async -> Bool {
        #if DEBUG
        return true
        #else
        guard case .verified(let transaction)? = try? await AppTransaction.shared else { return false }
        return transaction.environment != StoreKit.AppStore.Environment.production
        #endif
    }
}
