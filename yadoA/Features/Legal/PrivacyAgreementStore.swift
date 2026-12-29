import Foundation
import Observation

/// 隐私政策同意状态：中国大陆地区首次启动时先问「要联网吗」，同意之前 App 不发任何网络请求。
///
/// 对系统地区是中国大陆的用户生效（港澳台和其他地区不弹同意卡，联网不受限制）；
/// 系统地区不是中国大陆、但登录在广州服务器上的账号（App Store 地区是中国大陆，见 `ServerRegion`）也要同意，
/// 从登录后的下一次启动起生效，在联网之前弹卡，和系统地区是中国大陆的用户走同一套流程（见 `requireAgreementForMainlandAccount()`）。
/// 同意的是哪一版政策存在 UserDefaults 里，政策有大改时把 `currentVersion` 加 1，同意过旧版本的用户会再看到同意卡；
/// 点「先不联网」只记一个标记，App 进入完全离线的本地记账模式，之后启动不再弹卡，可以从「我的」页打开联网。
@Observable
final class PrivacyAgreementStore {
    /// 当前隐私政策的版本号；政策有大改时加 1，已同意的版本低于它时视为没同意，会再弹一次同意卡。
    ///
    /// 2：1.2 起头像、昵称经阿里云内容安全审核，头像存阿里云、腾讯云对象存储，新增了数据接收方（隐私政策承诺新增接收方要重新征得同意）。
    static let currentVersion = 2

    /// 已同意的政策版本号的存储键。
    static let agreedVersionKey = "privacy.agreement.agreedVersion"

    /// 「不同意」标记的存储键。
    static let declinedKey = "privacy.agreement.declined"

    /// 该地区是否需要先同意隐私政策：只有中国大陆需要，港澳台和其他地区都不需要。
    ///
    /// 按系统地区判断；App 内选的语言只影响界面语言，不影响这里。
    ///
    /// - Parameter region: 系统地区，通常取 `AppRegion.locale.region`（开发包可模拟别的地区）。
    static func requiresAgreement(region: Locale.Region?) -> Bool {
        region == .chinaMainland
    }

    /// 启动时登录的账号是否因为在广州服务器上而要先同意隐私政策。
    ///
    /// 只看已登录的账号：服务器地区在打开登录页之前就存下了，登录中途取消时它也留着，没登录不能算。
    ///
    /// - Parameters:
    ///   - isSignedIn: 本机是否持有登录凭证。
    ///   - serverRegion: 当前的服务器地区，通常取 `ServerRegion.current`。
    static func requiresAgreement(isSignedIn: Bool, serverRegion: ServerRegion) -> Bool {
        isSignedIn && serverRegion == .mainland
    }

    /// 清除同意状态和「不同意」标记，UI 自动化用来模拟首次启动。
    ///
    /// - Parameter defaults: 保存同意状态的存储。
    static func reset(in defaults: UserDefaults) {
        defaults.removeObject(forKey: agreedVersionKey)
        defaults.removeObject(forKey: declinedKey)
    }

    /// 已同意的政策版本号；没同意过为 0。
    private(set) var agreedVersion: Int

    /// 用户是否点过「不同意」。
    private(set) var isDeclined: Bool

    /// 离线模式下用户在「我的」页点了「开启联网」，同意卡正在重新展示。
    private(set) var isReviewPresented = false

    /// 当前是否需要先同意隐私政策：创建时按系统地区定下，启动时登录在广州的账号再由 `requireAgreementForMainlandAccount()` 打开。
    private var requiresAgreement: Bool

    /// 保存同意状态的存储。
    private let defaults: UserDefaults

    /// 创建同意状态，并读出上次保存的选择。
    ///
    /// - Parameters:
    ///   - defaults: 保存同意状态的存储，测试传入隔离实例。
    ///   - requiresAgreement: 当前是否需要同意，默认按系统地区判断。
    init(
        defaults: UserDefaults = .standard,
        requiresAgreement: Bool = PrivacyAgreementStore.requiresAgreement(region: AppRegion.locale.region)
    ) {
        self.defaults = defaults
        self.requiresAgreement = requiresAgreement
        agreedVersion = defaults.integer(forKey: Self.agreedVersionKey)
        isDeclined = defaults.bool(forKey: Self.declinedKey)
    }

    /// 启动时登录的账号在广州服务器上：系统地区不是中国大陆也要先同意（见 `requiresAgreement(isSignedIn:serverRegion:)`）。
    ///
    /// 只在 App 启动、还没发任何请求时调用（`yadoAApp.init` 建好 `AuthStore` 之后）；启动时没读出来的凭证
    /// 在回到前台时补读成功后，也会调用一次。本次使用中新登录时不打开，
    /// 免得同意卡突然盖住登录后的同步询问和引导；登录后的下一次启动起生效。
    func requireAgreementForMainlandAccount() {
        requiresAgreement = true
    }

    /// 是否已经同意当前版本的隐私政策。
    var hasAgreedCurrentVersion: Bool {
        agreedVersion >= Self.currentVersion
    }

    /// 是否允许联网：不需要同意的地区总是允许，需要同意的地区要先同意当前版本。
    var allowsNetwork: Bool {
        !requiresAgreement || hasAgreedCurrentVersion
    }

    /// 是否还要用户做选择：需要同意、没同意当前版本，而且没点过「不同意」。
    var needsDecision: Bool {
        requiresAgreement && !hasAgreedCurrentVersion && !isDeclined
    }

    /// 是否处于离线模式：不允许联网时 App 只做本地记账。
    var isOfflineMode: Bool {
        !allowsNetwork
    }

    /// 同意卡是否要盖在界面上：首次需要选择，或离线模式下用户主动重新查看。
    var isCardPresented: Bool {
        needsDecision || isReviewPresented
    }

    /// 同意当前版本：记下版本号、清除「不同意」标记并关掉同意卡，联网功能随即恢复。
    func agree() {
        defaults.set(Self.currentVersion, forKey: Self.agreedVersionKey)
        defaults.removeObject(forKey: Self.declinedKey)
        agreedVersion = Self.currentVersion
        isDeclined = false
        isReviewPresented = false
    }

    /// 不同意：记下「不同意」标记并关掉同意卡，App 保持离线模式；不碰已同意的版本号。
    func decline() {
        defaults.set(true, forKey: Self.declinedKey)
        isDeclined = true
        isReviewPresented = false
    }

    /// 离线模式下重新弹出同意卡；已经允许联网时什么都不做。
    func reviewAgain() {
        guard isOfflineMode else { return }
        isReviewPresented = true
    }
}
