import Foundation
import StoreKit

// MARK: - 免费额度

/// 免费额度的纯逻辑，不碰 StoreKit，方便测试
enum FreeQuota {
    /// 免费最多补多少张（照片 + 视频）
    static let limit = 100

    static func remaining(used: Int, isPro: Bool) -> Int {
        isPro ? .max : max(0, limit - used)
    }

    static func canFill(_ count: Int, used: Int, isPro: Bool) -> Bool {
        isPro || count <= max(0, limit - used)
    }
}

// MARK: - 解锁状态

/// 完整版是「一次买断」的非消耗型商品。
/// 状态以 StoreKit 的当前权益为准，免费计数存在本地。
@MainActor
final class ProStore: ObservableObject {

    static let shared = ProStore()
    static let productID = "com.hongfeng.gpsfill.pro"
    private static let usedKey = "freeFilledCount"

    @Published private(set) var product: Product?
    @Published private(set) var isPro = false
    @Published private(set) var isPurchasing = false
    @Published private(set) var message: String?
    @Published private(set) var freeUsed: Int

    private var updatesTask: Task<Void, Never>?
    private var started = false

    private init() {
        #if DEBUG
        // 调试用：启动时把额度清零 / 直接设成某个值，方便反复验证
        let env = ProcessInfo.processInfo.environment
        if env["GPSFILL_DEBUG_RESET_QUOTA"] == "1" {
            UserDefaults.standard.removeObject(forKey: Self.usedKey)
            KeychainStore.remove(Self.usedKey)
        }
        if let raw = env["GPSFILL_DEBUG_SET_USED"], let value = Int(raw) {
            UserDefaults.standard.set(value, forKey: Self.usedKey)
            KeychainStore.set(value, for: Self.usedKey)
        }
        #endif

        // 卸载重装时 UserDefaults 会归零，Keychain 不会，取两者里较大的那个
        let defaultsUsed = UserDefaults.standard.integer(forKey: Self.usedKey)
        let keychainUsed = KeychainStore.integer(for: Self.usedKey) ?? 0
        let used = max(defaultsUsed, keychainUsed)
        freeUsed = used
        if used > 0 {
            if used != defaultsUsed { UserDefaults.standard.set(used, forKey: Self.usedKey) }
            if used != keychainUsed { KeychainStore.set(used, for: Self.usedKey) }
        }

        #if DEBUG
        // 调试时强制解锁，方便看界面
        if ProcessInfo.processInfo.environment["GPSFILL_DEBUG_PRO"] == "1" { isPro = true }
        #endif
    }

    var freeLimit: Int { FreeQuota.limit }
    var remainingFree: Int { FreeQuota.remaining(used: freeUsed, isPro: isPro) }
    var isQuotaExhausted: Bool { !isPro && remainingFree == 0 }

    func canFill(_ count: Int) -> Bool {
        FreeQuota.canFill(count, used: freeUsed, isPro: isPro)
    }

    /// App 启动时调用：监听交易，拉商品价格和当前权益
    func start() {
        guard !started else { return }
        started = true

        updatesTask = Task { [weak self] in
            for await update in Transaction.updates {
                if case .verified(let transaction) = update {
                    if transaction.productID == Self.productID {
                        await self?.refreshEntitlement()
                    }
                    await transaction.finish()
                }
            }
        }

        Task {
            await loadProduct()
            await refreshEntitlement()
        }
    }

    func loadProduct() async {
        do {
            let products = try await Product.products(for: [Self.productID])
            product = products.first
        } catch {
            message = String(localized: "暂时拿不到价格，稍后再试")
        }
    }

    func refreshEntitlement() async {
        var active = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result, transaction.productID == Self.productID {
                active = true
            }
        }
        isPro = active
    }

    @discardableResult
    func purchase() async -> Bool {
        if product == nil {
            await loadProduct()
        }
        guard let product else {
            message = String(localized: "暂时拿不到商品信息，稍后再试")
            return false
        }

        isPurchasing = true
        message = nil
        defer { isPurchasing = false }

        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                switch verification {
                case .verified(let transaction):
                    await transaction.finish()
                    isPro = true
                    return true
                case .unverified:
                    message = String(localized: "购买校验没通过，请重试或点「恢复购买」")
                }
            case .userCancelled:
                break
            case .pending:
                message = String(localized: "购买待批准，批准后会自动解锁")
            @unknown default:
                break
            }
        } catch {
            message = String(localized: "购买失败：\(error.localizedDescription)")
        }
        return false
    }

    func restore() async {
        isPurchasing = true
        message = nil
        defer { isPurchasing = false }

        do {
            try await AppStore.sync()
            await refreshEntitlement()
            if !isPro { message = String(localized: "没有找到可恢复的购买") }
        } catch {
            message = String(localized: "恢复失败：\(error.localizedDescription)")
        }
    }

    /// 每成功写入一张，用掉一格免费额度（买断后不再计数）
    func recordFilled(_ count: Int) {
        guard count > 0, !isPro else { return }
        freeUsed += count
        UserDefaults.standard.set(freeUsed, forKey: Self.usedKey)
        KeychainStore.set(freeUsed, for: Self.usedKey)
    }

    #if DEBUG
    /// 测试用：把免费额度清零（两处一起清）
    func debugResetFreeQuota() {
        freeUsed = 0
        UserDefaults.standard.removeObject(forKey: Self.usedKey)
        KeychainStore.remove(Self.usedKey)
    }
    #endif
}
