import Foundation
import StoreKit
#if canImport(UIKit)
import UIKit
#endif

@MainActor
public final class StoreKitManager: ObservableObject {
    public static let shared = StoreKitManager()
    
    private let keyLocalProUnlocked = "ScrollSnap_IsLifetimeProUnlocked"
    private let keyLocalTier = "ScrollSnap_LocalTier"
    private let keyDebugForceFree = "ScrollSnap_DebugForceFree"
    
    @Published public private(set) var isProUser: Bool = false
    @Published public private(set) var currentTier: SubscriptionTier = .freeTier
    @Published public private(set) var availableProducts: [Product] = []
    
    /// Product IDs: ¥3.00/year Auto-Renewable Subscription & ¥18.00 Permanent Lifetime Unlock
    public static let annualTier1ProductId = "com.scrollsnap.annual.tier1"
    public static let lifetimeTier1ProductId = "com.scrollsnap.lifetime.tier1"
    
    public var annualProduct: Product? {
        availableProducts.first(where: { $0.id == Self.annualTier1ProductId })
    }
    
    public var lifetimeProduct: Product? {
        availableProducts.first(where: { $0.id == Self.lifetimeTier1ProductId })
    }
    
    public var annualPriceText: String {
        annualProduct?.displayPrice ?? AppL10n.t("¥3.00", "$0.99")
    }
    
    public var lifetimePriceText: String {
        lifetimeProduct?.displayPrice ?? AppL10n.t("¥18.00", "$2.99")
    }
    
    private var transactionListener: Task<Void, Never>?
    
    private init() {
        #if DEBUG
        let isDebugForcedFree = UserDefaults.standard.bool(forKey: keyDebugForceFree)
        #else
        let isDebugForcedFree = false
        #endif
        if !isDebugForcedFree && UserDefaults.standard.bool(forKey: keyLocalProUnlocked) {
            let savedRaw = UserDefaults.standard.string(forKey: keyLocalTier) ?? SubscriptionTier.lifetimePro.rawValue
            self.isProUser = true
            self.currentTier = SubscriptionTier(rawValue: savedRaw) ?? .lifetimePro
        }
        transactionListener = listenForTransactions()
        Task {
            await updatePurchasedStatus()
            await fetchProducts()
        }
    }
    
    deinit {
        transactionListener?.cancel()
    }
    
    public func listenForTransactions() -> Task<Void, Never> {
        Task.detached { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let transaction) = result {
                    await self?.updatePurchasedStatus()
                    await transaction.finish()
                }
            }
        }
    }
    
    public func updatePurchasedStatus() async {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: keyDebugForceFree) {
            self.isProUser = false
            self.currentTier = .freeTier
            return
        }
        #endif
        
        var foundTier: SubscriptionTier? = nil
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result, transaction.revocationDate == nil {
                if transaction.productID == Self.lifetimeTier1ProductId {
                    foundTier = .lifetimePro
                    break
                } else if transaction.productID == Self.annualTier1ProductId {
                    foundTier = .annualPro
                }
            }
        }
        if let tier = foundTier {
            UserDefaults.standard.set(true, forKey: keyLocalProUnlocked)
            UserDefaults.standard.set(tier.rawValue, forKey: keyLocalTier)
            self.isProUser = true
            self.currentTier = tier
            return
        }
        #if DEBUG
        if UserDefaults.standard.bool(forKey: keyLocalProUnlocked) {
            let savedRaw = UserDefaults.standard.string(forKey: keyLocalTier) ?? SubscriptionTier.lifetimePro.rawValue
            self.isProUser = true
            self.currentTier = SubscriptionTier(rawValue: savedRaw) ?? .lifetimePro
            return
        }
        #else
        UserDefaults.standard.set(false, forKey: keyLocalProUnlocked)
        UserDefaults.standard.removeObject(forKey: keyLocalTier)
        #endif
        self.isProUser = false
        self.currentTier = .freeTier
    }
    
    public func fetchProducts() async {
        do {
            let products = try await Product.products(for: [Self.annualTier1ProductId, Self.lifetimeTier1ProductId])
            self.availableProducts = products
        } catch {
            self.availableProducts = []
        }
    }
    
    public func purchaseAnnualUnlock() async throws -> Bool {
        return try await purchaseProduct(id: Self.annualTier1ProductId, fallbackTier: .annualPro)
    }
    
    public func purchaseLifetimeUnlock() async throws -> Bool {
        return try await purchaseProduct(id: Self.lifetimeTier1ProductId, fallbackTier: .lifetimePro)
    }
    
    private func purchaseProduct(id productId: String, fallbackTier: SubscriptionTier) async throws -> Bool {
        if let product = availableProducts.first(where: { $0.id == productId }) {
            return try await purchase(product: product)
        }
        
        let products = (try? await Product.products(for: [productId])) ?? []
        if let product = products.first {
            return try await purchase(product: product)
        }
        
        #if DEBUG
        // 开发者/本地调试环境兜底：当未连接 App Store Connect 内购配置时，直接本地解锁 Pro
        unlockLocally(tier: fallbackTier)
        return true
        #else
        // 正式发布环境：必须连接苹果 App Store 官方服务器发起真实交易
        return false
        #endif
    }
    
    public func unlockLocally(tier: SubscriptionTier = .lifetimePro) {
        #if DEBUG
        UserDefaults.standard.set(false, forKey: keyDebugForceFree)
        #endif
        UserDefaults.standard.set(true, forKey: keyLocalProUnlocked)
        UserDefaults.standard.set(tier.rawValue, forKey: keyLocalTier)
        self.isProUser = true
        self.currentTier = tier
    }
    
    public func resetToFree() {
        #if DEBUG
        UserDefaults.standard.set(true, forKey: keyDebugForceFree)
        #endif
        UserDefaults.standard.set(false, forKey: keyLocalProUnlocked)
        UserDefaults.standard.removeObject(forKey: keyLocalTier)
        self.isProUser = false
        self.currentTier = .freeTier
    }
    
    public func toggleDebugProStatus() {
        if isProUser {
            resetToFree()
        } else {
            unlockLocally()
        }
    }
    
    public func purchase(product: Product) async throws -> Bool {
        let result = try await product.purchase()
        switch result {
        case .success(let verification):
            if case .verified(let transaction) = verification {
                #if DEBUG
                UserDefaults.standard.set(false, forKey: keyDebugForceFree)
                #endif
                UserDefaults.standard.set(true, forKey: keyLocalProUnlocked)
                await updatePurchasedStatus()
                await transaction.finish()
                return true
            }
            return false
        case .userCancelled, .pending:
            return false
        @unknown default:
            return false
        }
    }
    
    public func restorePurchases() async {
        #if DEBUG
        UserDefaults.standard.set(false, forKey: keyDebugForceFree)
        #endif
        try? await AppStore.sync()
        await updatePurchasedStatus()
    }
    
    /// Refreshes local entitlements immediately after App Store offer code redemption completes.
    public func refreshAfterOfferCodeRedemption() async {
        #if DEBUG
        UserDefaults.standard.set(false, forKey: keyDebugForceFree)
        #endif
        await updatePurchasedStatus()
    }
    
    /// Presents the native App Store Manage Subscriptions sheet, falling back to Apple's subscriptions URL.
    public func openManageSubscriptions() async {
        #if canImport(UIKit)
        if let scene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene {
            do {
                try await AppStore.showManageSubscriptions(in: scene)
                return
            } catch {
                // Fall back to Apple ID subscriptions webpage below
            }
        }
        if let url = URL(string: "https://apps.apple.com/account/subscriptions") {
            await UIApplication.shared.open(url)
        }
        #endif
    }
}
