import Foundation
import os

/// 线上包连哪一套服务器：中国大陆的账号在广州（`cn-` 开头的域名），其他地区的账号在美国。
///
/// 两套服务器的账号和数据互不相通，所以地区在**登录时**按 App Store 地区（StoreKit `Storefront`）定下来
/// （读 App Store 地区超时才退回按手机地区判断，见 `lookUpStorefront(timeout:read:)`），
/// 存在本机，到退出登录前都不变：出差、开 VPN、换 App Store 地区都不影响已登录的账号。退出登录或注销后清掉，
/// 下次登录重新判断。本机没存过（含这个功能上线前就已登录的老用户，他们的账号都在美国）一律按 `.global`。
///
/// 只影响线上环境（`AppEnvironment.prod`）；dev 环境只有 Mac mini 上一套服务，地区存了也不起作用，见 `AuthConfig.values(for:region:)`。
/// 和开发页「地区测试」里的 `AppRegion`（模拟手机地区，影响币种、金额写法）是两回事。
nonisolated enum ServerRegion: String, CaseIterable, Sendable {
    /// 美国服务器：中国大陆以外的所有地区，以及读到的 App Store 地区为空（没登 App Store）的情况。
    case global

    /// 广州服务器：App Store 地区为中国大陆（`CHN`）的账号。
    case mainland

    /// 本机存放已选定地区的 UserDefaults 键；值是 `rawValue`。
    static let storageKey = "auth.serverRegion"

    /// 当前选定的地区，读 `UserDefaults.standard`。
    static var current: ServerRegion {
        stored(in: .standard)
    }

    /// 读取存下的地区；没存过或存的值认不出时按 `.global`。
    ///
    /// - Parameter defaults: 存放地区的 UserDefaults。
    /// - Returns: 存下的地区。
    static func stored(in defaults: UserDefaults) -> ServerRegion {
        stored(rawValue: defaults.string(forKey: storageKey))
    }

    /// 把 `storageKey` 下存的原始值换成地区；没存过或认不出时按 `.global`。
    ///
    /// 界面用 `@AppStorage(storageKey)` 观察存的值时经它换算，和 `stored(in:)` 的规则一致。
    ///
    /// - Parameter rawValue: 存下的原始值。
    /// - Returns: 对应的地区。
    static func stored(rawValue: String?) -> ServerRegion {
        rawValue.flatMap(ServerRegion.init(rawValue:)) ?? .global
    }

    /// 存下登录时选定的地区。只能在未登录时调用：已登录时换地区，凭证就和服务器对不上了。
    ///
    /// - Parameters:
    ///   - region: 选定的地区。
    ///   - defaults: 存放地区的 UserDefaults。
    static func save(_ region: ServerRegion, to defaults: UserDefaults) {
        defaults.set(region.rawValue, forKey: storageKey)
    }

    /// 退出登录或注销后清掉存下的地区，回到默认的 `.global`，下次登录时重新判断。
    ///
    /// - Parameter defaults: 存放地区的 UserDefaults。
    static func reset(in defaults: UserDefaults) {
        defaults.removeObject(forKey: storageKey)
    }

    /// 按 App Store 地区判断该连哪套服务器。
    ///
    /// - Parameter countryCode: StoreKit `Storefront.countryCode`（ISO 3166-1 三位字母码，大陆是 `CHN`）；读不到时为 nil。
    /// - Returns: `CHN` 为 `.mainland`，其他地区或读不到时为 `.global`。
    static func forStorefront(countryCode: String?) -> ServerRegion {
        countryCode?.trimmingCharacters(in: .whitespaces).uppercased() == "CHN" ? .mainland : .global
    }

    /// 按登录凭证的签发方认出它属于哪套线上服务器。
    ///
    /// 删掉 App 重装后，UserDefaults 里存的地区没了（回到默认的美国），钥匙串里的凭证却还在；
    /// 启动时用它把地区改回凭证所属的那套，免得拿广州的凭证去连美国。
    ///
    /// - Parameters:
    ///   - issuer: ID token 的 `iss`，形如 `https://cn-accounts.yado1225.top/oidc`。
    ///   - environment: 构建所连的环境；dev 只有一套服务，恒为 nil。
    /// - Returns: 凭证所属的地区；dev 环境或认不出时为 nil。
    static func forIssuer(_ issuer: String, environment: AppEnvironment) -> ServerRegion? {
        guard environment == .prod else { return nil }
        return allCases.first { region in
            let endpoint = AuthConfig.values(for: environment, region: region).endpoint
            return issuer == endpoint || issuer.hasPrefix(endpoint + "/")
        }
    }

    /// 按服务器地区区分的账号键：“地区:用户 ID”，例如 `mainland:abc123`。
    ///
    /// 2026-12-03 复制到两套服务器的老账号用户 ID 相同，本机按账号记的东西（AI 记账说明的同意、内存里的余额、
    /// 商品列表、未读数）只按用户 ID 区分，会把一套服务器上的状态当成另一套的。
    ///
    /// - Parameter userID: 登录账号的用户 ID。
    /// - Returns: 带地区的账号键。
    func accountKey(for userID: String) -> String {
        "\(rawValue):\(userID)"
    }

    /// 未登录试用 AI 时按地区区分的键：“地区:guest”，例如 `mainland:guest`。
    ///
    /// 未登录时“AI 记账说明”的同意记在这个键下；两套服务器的说明写的接收方不同，所以也分地区。
    /// Logto 的用户 ID 是随机生成的长串，不会和 `guest` 撞上。
    var guestAccountKey: String {
        "\(rawValue):guest"
    }

    /// 「帮忙改进 AI」说明里，句子存在哪里、交给谁整理的文案 key。
    var aiImproveStorageLocalizationKey: String {
        "ai.improve.note.storage.\(rawValue)"
    }

    /// 按手机地区判断该连哪套服务器，只在读 App Store 地区超时时用。
    ///
    /// - Parameter code: 手机地区的两位代码，登录时传 `AppRegion.code`；取不到时为 nil。
    /// - Returns: `CN` 为 `.mainland`，其他地区或取不到时为 `.global`。
    static func forPhoneRegion(code: String?) -> ServerRegion {
        AppRegion.normalizedCode(code) == "CN" ? .mainland : .global
    }

    /// 登录时最终采用的地区：开发页手动选过时用手动选的；否则读到 App Store 地区就按它判断（读到空值按 `.global`），
    /// 读超时才按手机地区判断。
    ///
    /// - Parameters:
    ///   - storefront: 读 App Store 地区的结果。
    ///   - phoneRegionCode: 手机地区的两位代码（`AppRegion.code`），只在超时时用。
    ///   - override: 开发页手动选的地区；没选时为 nil（正式包恒为 nil）。
    /// - Returns: 本次登录要连的地区。
    static func resolved(
        storefront: StorefrontLookup,
        phoneRegionCode: String?,
        override: ServerRegion?
    ) -> ServerRegion {
        if let override { return override }
        switch storefront {
        case let .read(countryCode):
            return forStorefront(countryCode: countryCode)
        case .timedOut:
            return forPhoneRegion(code: phoneRegionCode)
        }
    }

    /// 按 App Store 地区判断该连哪套服务器，规则同 `resolved(storefront:phoneRegionCode:override:)`：
    /// 开发页手动选过时用手动选的，否则限时读 App Store 地区，超时才按手机地区。只算出结果，不存下来。
    ///
    /// 登录前定地区、未登录时发不带凭证的请求（例如会员页的档位）都用它；未登录时本机没存地区，`current` 恒为 `.global`，不能代表用户所在的商店。
    ///
    /// - Parameter read: 读取 App Store 地区（`Storefront.countryCode`）的动作，读到空值时返回 nil。
    /// - Returns: 该连的地区。
    static func resolvedFromStorefront(read: @escaping @Sendable () async -> String?) async -> ServerRegion {
        // StoreKit 偶尔卡住不返回，限时读取
        let storefront = await lookUpStorefront(read: read)
        return resolved(storefront: storefront, phoneRegionCode: AppRegion.code, override: debugOverride)
    }

    /// 登录时读 App Store 地区最多等多久。StoreKit 偶尔会卡住不返回，不设上限时登录按钮会一直转圈。
    static let storefrontTimeout: Duration = .seconds(5)

    /// 读 App Store 地区，最多等 `timeout`；到点还没读完就返回 `.timedOut`，不等那次读取结束。
    ///
    /// 不用 TaskGroup 赛跑：TaskGroup 退出前要等所有子任务结束，卡住的读取会把它一起拖住。
    /// 这里让读取和计时各跑在一个独立任务里，谁先完成谁恢复续体，只恢复一次（`StorefrontLookupGate`）；
    /// 读取先完成时取消计时，超时后读取任务留着自己结束，结果被丢弃。
    ///
    /// - Parameters:
    ///   - timeout: 最多等多久，默认 `storefrontTimeout`；测试里传很短的值。
    ///   - read: 读取 App Store 地区（`Storefront.countryCode`）的动作，读到空值时返回 nil。
    /// - Returns: 读到的结果，或 `.timedOut`。
    static func lookUpStorefront(
        timeout: Duration = storefrontTimeout,
        read: @escaping @Sendable () async -> String?
    ) async -> StorefrontLookup {
        await withCheckedContinuation { continuation in
            let gate = StorefrontLookupGate(continuation)
            let timer = Task {
                // 被取消说明已经读完，不再恢复
                guard (try? await Task.sleep(for: timeout)) != nil else { return }
                gate.resume(returning: .timedOut)
            }
            Task {
                let countryCode = await read()
                gate.resume(returning: .read(countryCode))
                timer.cancel()
            }
        }
    }

    #if DEBUG
    /// 开发页手动指定地区时存放的 UserDefaults 键；没存表示登录时按 App Store 地区判断。
    ///
    /// 用来拿 DebugProd 包测大陆那套服务器。退出登录不清掉它，下次登录照样按它来。
    static let debugOverrideStorageKey = "developer.serverRegionOverride"
    #endif

    /// 开发页手动指定的地区；没指定或正式包为 nil。
    static var debugOverride: ServerRegion? {
        #if DEBUG
        UserDefaults.standard.string(forKey: debugOverrideStorageKey).flatMap(ServerRegion.init(rawValue:))
        #else
        nil
        #endif
    }

    /// 开发页显示用的本地化文案键。
    var localizationKey: String {
        switch self {
        case .global: "developer.serverRegion.global"
        case .mainland: "developer.serverRegion.mainland"
        }
    }

    /// 设置页最底下显示的地区名称（服务器所在地：美国、中国大陆）的本地化文案键。
    var settingsLocalizationKey: String {
        switch self {
        case .global: "settings.serverRegion.global"
        case .mainland: "settings.serverRegion.mainland"
        }
    }

    /// “AI 记账说明”里“发给谁”一段的本地化文案键：两地的 AI 服务商和处理地点不同（广州只用境内的，美国用 OpenRouter）。
    ///
    /// 美国的服务商会换，完整名单以第三方信息共享清单为准；大陆写明平时是哪家、选 DeepSeek 时是哪家，
    /// 用户在这里同意过，之后选 DeepSeek 就不用再问。
    var aiConsentRecipientLocalizationKey: String {
        switch self {
        case .global: "ai.consent.recipient.body.global"
        case .mainland: "ai.consent.recipient.body.mainland"
        }
    }

    /// 首次使用 AI 的小卡上，接在正文后面说「发给谁」的那半句的本地化文案键；完整的说法见 `aiConsentRecipientLocalizationKey`。
    var aiConsentPromptRecipientLocalizationKey: String {
        switch self {
        case .global: "ai.consent.prompt.recipient.global"
        case .mainland: "ai.consent.prompt.recipient.mainland"
        }
    }

    /// 同一句「发给谁」，但把 DeepSeek 也写进去的说法的本地化文案键：AI 记账的小卡用，一次问清，之后选 DeepSeek 不再问。
    ///
    /// 其他地区选 DeepSeek 时仍经 OpenRouter 转发，接收方没变，用原来那句。
    var aiConsentPromptRecipientWithDeepSeekLocalizationKey: String {
        switch self {
        case .global: aiConsentPromptRecipientLocalizationKey
        case .mainland: "ai.consent.prompt.recipient.mainland.deepseek"
        }
    }
}

/// 登录时读 App Store 地区的结果。
nonisolated enum StorefrontLookup: Equatable, Sendable {
    /// 在时限内读完了；值为 `Storefront.countryCode`，没登 App Store 等读到空值时为 nil。
    case read(String?)

    /// 到时限还没读完，改按手机地区判断。
    case timedOut
}

/// 保证读 App Store 地区的续体只恢复一次：读取和计时谁先到谁恢复，后到的什么都不做。
///
/// 续体放在锁里，取出即清空，两个任务同时到达也只有一个拿得到。
nonisolated private final class StorefrontLookupGate: Sendable {
    /// 还没恢复的续体；恢复后为 nil。
    private let continuation: OSAllocatedUnfairLock<CheckedContinuation<StorefrontLookup, Never>?>

    /// - Parameter continuation: 要恢复的续体。
    init(_ continuation: CheckedContinuation<StorefrontLookup, Never>) {
        self.continuation = OSAllocatedUnfairLock(initialState: continuation)
    }

    /// 第一次调用时用 `result` 恢复续体，之后的调用直接忽略。
    ///
    /// - Parameter result: 读取结果或超时。
    func resume(returning result: StorefrontLookup) {
        let pending = continuation.withLock { state in
            defer { state = nil }
            return state
        }
        pending?.resume(returning: result)
    }
}
