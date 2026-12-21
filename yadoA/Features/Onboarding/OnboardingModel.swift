import Foundation
import Observation
import SwiftData
import UIKit

/// 首次引导在纸上依次写下的每一行；原始值用于保存进度，不能随意改名。
///
/// 2026-12 去掉了「启动页面」一行，账号一行也不再问「用过芽豆系列吗」：存着旧行的进度解不出来，从开场重来（最后一页之前什么都没写入，重来不丢数据）。
enum OnboardingStep: String, Codable, CaseIterable {
    /// 开场：写出品牌标记和产品名，豆子落到纸上。
    case opening
    /// 本地承诺：账本只存在这台手机上；底部给已有芽豆账号的人一个登录入口。
    case privacy
    /// 芽豆账号：只在已登录时出现，认出老用户，再问账本要不要同步到云端。
    case account
    /// 演示：说一句话，同时记两笔、删一笔。
    case voiceDemo
    /// 演示：付完款敲两下手机背面，自动记一笔（截图记账，会员功能）；只在 iPhone 上出现。
    case screenshot
    /// 演示：钱花在哪、怎么变、还剩多少。
    case insight
    /// 建账户：钱放在哪。
    case accounts
    /// 登录邀请：只在未登录时出现。
    case signIn
    /// 第一页：前面的回答写成一份清单，芽随之长出；点按钮一次写入所有回答，撕下这页纸进入首页。
    case plant
}

/// 账号这一步的结果。
enum OnboardingAccountOutcome: String, Codable {
    /// 已登录芽豆账号：引导开始时就已登录，或在引导里（隐私页的入口、登录邀请）登录成功。
    case signedIn
}

/// 账本存在哪里。
enum OnboardingSyncChoice: String, Codable {
    /// 开启云同步。
    case cloud
    /// 只存在本机。
    case localOnly
}

/// 引导里可以直接建的账户：都是不用再选机构、名字也不用改的常见账户；银行卡等之后在账户页添加。
///
/// 现金各地区都有，其余按手机地区列当地常用的钱包或先买后付（大陆是微信、支付宝、花呗），见 `options(region:)`。
/// 原始值存进引导进度：现金是 `cash`，其余是模板编号的最后一段（如 `wechat`、`paypal`），和旧版本存的值一致。
struct OnboardingAccountOption: RawRepresentable, Codable, Hashable, Identifiable, Sendable {
    /// 存进引导进度和余额字典的稳定标识。
    let rawValue: String

    /// 对应的静态模板；现金没有模板。
    let template: AccountTemplate?

    /// 由存下来的标识还原选项；不认识的标识返回 `nil`。
    ///
    /// - Parameter rawValue: `cash`，或钱包、先买后付模板编号的最后一段。
    init?(rawValue: String) {
        if rawValue == Self.cashRawValue {
            self.rawValue = rawValue
            template = nil
            return
        }
        let candidates = [AccountType.virtualAccount, .creditCard].compactMap {
            AccountTemplate.template(id: "\($0.rawValue).\(rawValue)")
        }
        guard let template = candidates.first else { return nil }
        self.rawValue = rawValue
        self.template = template
    }

    /// 由模板编号得到选项。
    ///
    /// - Parameter templateID: 钱包或先买后付的模板编号，例如 `virtualAccount.paypal`。
    init?(templateID: String) {
        guard let code = templateID.split(separator: ".").last else { return nil }
        self.init(rawValue: String(code))
    }

    /// 从引导进度里读出：存的是单个字符串，和旧版本的枚举原始值写法相同。
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let rawValue = try container.decode(String.self)
        guard let option = Self(rawValue: rawValue) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "未知的引导账户选项：\(rawValue)"
            )
        }
        self = option
    }

    /// 写进引导进度：只存原始值字符串。
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    /// 现金的标识。
    private static let cashRawValue = "cash"

    /// 现金。
    static let cash = OnboardingAccountOption(rawValue: cashRawValue)!
    /// 微信钱包。
    static let wechat = OnboardingAccountOption(rawValue: "wechat")!
    /// 支付宝。
    static let alipay = OnboardingAccountOption(rawValue: "alipay")!
    /// 花呗，记为信用账户，填的是欠款。
    static let huabei = OnboardingAccountOption(rawValue: "huabei")!

    /// 某个地区引导里列出的账户：现金在最前，后面是当地常用的钱包或先买后付。
    ///
    /// - Parameter region: 两位大写地区代码，通常取 `AppRegion.code`。
    /// - Returns: 按显示顺序排列的选项。
    static func options(region: String?) -> [OnboardingAccountOption] {
        [.cash] + AccountTemplate.lineup(region: region).onboardingTemplateIDs.compactMap { Self(templateID: $0) }
    }

    /// 稳定标识。
    var id: String { rawValue }

    /// 对应的账户类型。
    var accountType: AccountType {
        template?.accountType ?? .cash
    }

    /// 选项上显示的名称，与建好后账户页上的名称一致。
    func title(locale: Locale) -> String {
        template?.name(locale: locale) ?? accountType.title(locale: locale)
    }

    /// 生成账户草稿；余额没填时按 0 建。
    ///
    /// - Parameters:
    ///   - amountText: 用户填的余额或欠款。
    ///   - locale: 解析金额与预填名称使用的语言环境。
    /// - Returns: 待保存的账户草稿。
    func accountDraft(amountText: String, locale: Locale) -> AccountDraft {
        // 没填的余额由 `AccountDraft.openingBalance` 统一按 0 处理
        AccountDraft(
            accountType: accountType,
            template: template,
            amountText: amountText.trimmingCharacters(in: .whitespacesAndNewlines),
            locale: locale
        )
    }

    /// 用户填的余额是否可以保存：没填或是合法金额。
    ///
    /// - Parameters:
    ///   - amountText: 用户填的余额或欠款。
    ///   - locale: 解析金额使用的语言环境。
    ///   - fractionDigits: 允许的小数位数，取 `BookkeepingCurrency.inputFractionDigits(for:)`；无小数的币种传 0，默认是存储精度两位。
    static func isValidAmount(_ amountText: String, locale: Locale, fractionDigits: Int = 2) -> Bool {
        AccountDraft.openingBalance(from: amountText, locale: locale, fractionDigits: fractionDigits) != nil
    }
}

/// 引导中的回答草稿；最后一页点按钮之前不写入账本和设置。
struct OnboardingDraft: Codable, Equatable {
    /// 账号这一步的结果；还没答时为 nil。
    var accountOutcome: OnboardingAccountOutcome?

    /// 账本存在哪里；没登录或还没答时为 nil，按只存在本机处理。
    var syncChoice: OnboardingSyncChoice?

    /// 开启同步后云端已经有账户，跳过建账户这一步，避免和云端的账户重复。
    var hasCloudAccounts = false

    /// 选中的账户，按选择顺序排列；第一个可记账的会成为默认记账账户。
    var accounts: [OnboardingAccountOption] = []

    /// 各账户填的余额，键为 `OnboardingAccountOption.rawValue`。
    var balances: [String: String] = [:]

    /// 建账户这一步是否答过；什么都不选直接继续也算答过。
    var hasAnsweredAccounts = false

    /// 在建账户这一步选的记账币种（ISO 4217）；没改过时为 nil，沿用手机地区的默认币种。
    ///
    /// 可选字段：之前版本保存的进度里没有它，解码时为 nil。最后一页写入时才生效，账户按它建。
    var currencyCode: String?
}

/// 保存在本机的引导进度，中途退出后下次从这一行继续。
struct OnboardingProgress: Codable, Equatable {
    /// 当前这一行。
    var step: OnboardingStep = .opening

    /// 回答草稿。
    var draft = OnboardingDraft()

    /// 已经答过的行，按答题顺序排列。
    var answered: [OnboardingStep] = []
}

/// 首次引导的状态：当前写到哪一行、回答草稿，以及跳过、回改、写入、完成。
///
/// 中途退出时进度保存在本机，下次从同一行继续；最后一页点按钮时才一次写入账户并标记完成。
/// 重看引导时走一遍除登录、同步以外的所有行，但不保存进度、不写入任何数据。
@MainActor
@Observable
final class OnboardingStore: Identifiable {
    /// 引导的用途。
    enum Mode: Equatable {
        /// 第一次打开 App。
        case firstLaunch
        /// 从设置里重看：走一遍演示、建账户和第一页，不写入数据，也不触发登录和同步。
        case replay
    }

    /// 引导是否已完成或跳过的本机标记；为 true 时启动不再出现引导。
    static let completedKey = "onboarding.completed"

    /// 引导进度的本机存储键。
    static let progressKey = "onboarding.progress"

    /// 读取引导是否已完成。
    ///
    /// - Parameter defaults: 保存标记的本机存储，测试时可注入隔离实例。
    static func isCompleted(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: completedKey)
    }

    /// 引导的用途。
    let mode: Mode

    /// 当前这一行。
    private(set) var step: OnboardingStep

    /// 回答草稿；每次修改都保存进度。
    var draft: OnboardingDraft {
        didSet { save() }
    }

    /// 已经答过的行，按答题顺序排列。
    private(set) var answered: [OnboardingStep]

    /// 是否已经写入：写入完成后不能再回到前面改答案。
    private(set) var isCommitted = false

    /// 最近一次换行是否是回到前面的某一行，决定过渡方向。
    private(set) var isGoingBack = false

    /// 是否处于离线模式：中国大陆地区没有同意隐私政策时为 true。
    ///
    /// 离线模式下引导跳过「芽豆账号」和「登录邀请」两行，它们都要联网；只是运行时状态，不写进进度。
    private(set) var isOffline = false

    /// 是否出现截图记账那一行：它演示的是轻点手机背面，只有 iPhone 有，iPad 上不出现。
    let showsScreenshotDemo: Bool

    private let defaults: UserDefaults

    /// 创建引导状态；首次引导读取上次没走完的进度。
    ///
    /// - Parameters:
    ///   - mode: 引导用途。
    ///   - defaults: 保存进度的本机存储。
    ///   - showsScreenshotDemo: 是否出现截图记账那一行；默认只在 iPhone 上出现，测试时可指定。
    init(mode: Mode = .firstLaunch, defaults: UserDefaults = .standard, showsScreenshotDemo: Bool? = nil) {
        self.mode = mode
        self.defaults = defaults
        self.showsScreenshotDemo = showsScreenshotDemo ?? (UIDevice.current.userInterfaceIdiom == .phone)
        let progress = mode == .firstLaunch
            ? defaults.data(forKey: Self.progressKey).flatMap { try? JSONDecoder().decode(OnboardingProgress.self, from: $0) }
            : nil
        // 进度停在截图记账、这台设备却不出现这一行（例如换到了 iPad）时，接着往后写
        let savedStep = progress?.step ?? .opening
        step = savedStep == .screenshot && !self.showsScreenshotDemo ? .insight : savedStep
        draft = progress?.draft ?? OnboardingDraft()
        answered = progress?.answered ?? []
    }

    /// 切换离线模式；不同意隐私政策时跳过账号和登录邀请两行。
    ///
    /// 切到离线时，如果当前正停在已被跳过的行（账号或登录邀请），换到新序列里第一个还没答过的行，找不到就落在第一页。
    ///
    /// - Parameter isOffline: 是否处于离线模式。
    func setOffline(_ isOffline: Bool) {
        guard self.isOffline != isOffline else { return }
        self.isOffline = isOffline
        guard isOffline else { return }
        let steps = sequence(isSignedIn: false)
        guard !steps.contains(step) else { return }
        isGoingBack = false
        step = steps.first { !answered.contains($0) } ?? .plant
        save()
    }

    /// 本次引导依次要写的行。
    ///
    /// 新用户只在第一页之前被邀请登录一次；已有账号的人在隐私页底部就能登录，登录后紧接着问同步，
    /// 这样云端已有账户时可以跳过建账户，不会建出重复的账户。
    /// 截图记账紧跟在语音演示后面，两种记法挨着讲；iPad 上没有这一行。
    /// - Parameter isSignedIn: 当前是否已登录：已登录时出现账号这一行、不再出现登录邀请。
    /// - Returns: 从开场到第一页的行；第一页总是最后一行。
    func sequence(isSignedIn: Bool) -> [OnboardingStep] {
        let demos: [OnboardingStep] = showsScreenshotDemo ? [.voiceDemo, .screenshot, .insight] : [.voiceDemo, .insight]
        // 重看时跳过账号这一行和登录邀请，它们会真的登录、开同步
        if mode == .replay {
            return [.opening, .privacy] + demos + [.accounts, .plant]
        }
        var steps: [OnboardingStep] = [.opening, .privacy]
        // 离线模式（没同意隐私政策）不联网，跳过账号和登录邀请两行；
        // 停在账号这一行时仍保留它（例如刚在登录邀请里登录、跳回这里问同步），位置才找得到
        if !isOffline, isSignedIn || step == .account {
            steps.append(.account)
        }
        steps += demos
        if !draft.hasCloudAccounts {
            steps.append(.accounts)
        }
        // 在登录邀请这一行登录成功时仍保留它，后面的行才找得到位置
        if !isOffline, !isSignedIn || step == .signIn {
            steps.append(.signIn)
        }
        steps.append(.plant)
        return steps
    }

    /// 当前这一行在整个引导中的进度，0 为开场，1 为最后一行。
    ///
    /// - Parameter isSignedIn: 当前是否已登录。
    func progress(isSignedIn: Bool) -> Double {
        let steps = sequence(isSignedIn: isSignedIn)
        guard steps.count > 1, let index = steps.firstIndex(of: step) else { return 0 }
        return Double(index) / Double(steps.count - 1)
    }

    /// 写完这一行，换到下一行；回改完前面某一行时，直接回到原来写到的地方（后面第一个还没答的行）。
    ///
    /// - Parameter isSignedIn: 当前是否已登录。
    /// - Returns: 已经是最后一行、引导该结束时返回 false。
    @discardableResult
    func advance(isSignedIn: Bool) -> Bool {
        let steps = sequence(isSignedIn: isSignedIn)
        guard let index = steps.firstIndex(of: step), index + 1 < steps.count else { return false }
        if !answered.contains(step) {
            answered.append(step)
        }
        let rest = steps[(index + 1)...]
        isGoingBack = false
        step = rest.first { !answered.contains($0) } ?? steps[index + 1]
        save()
        return true
    }

    /// 点上方的灰色小字，回到那一行改答案；后面答过的保留。写入之后不能再回去。
    ///
    /// - Parameter target: 要回到的行，必须是已经答过的。
    func goBack(to target: OnboardingStep) {
        guard !isCommitted, answered.contains(target), target != step else { return }
        isGoingBack = true
        step = target
        save()
    }

    /// 跳到前面某一行补问一句，过渡仍是往下写；例如在登录邀请里登录后，跳到账号那一行问要不要同步。
    ///
    /// 这一行可以是还没答过的：账号这一行只在登录后才出现。补完后 `advance` 会直接回到后面第一个还没答的行。
    /// - Parameter target: 要补问的行。
    func revisit(_ target: OnboardingStep) {
        guard !isCommitted, target != step else { return }
        isGoingBack = false
        step = target
        save()
    }

    /// 跳过引导：不写入任何草稿，标记完成，下次启动不再出现。
    func skip() {
        guard mode == .firstLaunch else { return }
        defaults.set(true, forKey: Self.completedKey)
        defaults.removeObject(forKey: Self.progressKey)
    }

    /// 写入：一次写入账户，并标记引导完成；任何一步失败都不写入。
    ///
    /// 重看引导时什么都不写。
    /// - Parameters:
    ///   - container: 应用持有的本地财务容器。
    ///   - locale: 解析余额与预填账户名称使用的语言环境。
    /// - Throws: 账户校验或保存失败时抛出，此时设置和完成标记都不变。
    func commit(container: ModelContainer, locale: Locale) throws {
        guard mode == .firstLaunch, !isCommitted else { return }
        try OnboardingCommit.apply(draft, container: container, defaults: defaults, locale: locale)
        isCommitted = true
    }

    /// 保存进度；写入之后和重看引导时不保存。
    private func save() {
        guard mode == .firstLaunch, !isCommitted else { return }
        let progress = OnboardingProgress(step: step, draft: draft, answered: answered)
        if let data = try? JSONEncoder().encode(progress) {
            defaults.set(data, forKey: Self.progressKey)
        }
    }
}

/// 最后一页点按钮时的一次性写入。
enum OnboardingCommit {
    /// 写入账户，并标记引导完成。
    ///
    /// 账户在同一个 context 里一次保存，全部成功后才写完成标记；失败时什么都不变，可以再按一次。
    /// 启动页面不在引导里问（刚装的人还不知道选哪个），保持默认的记账页，之后在设置里改。
    /// 草稿里选了记账币种、并且本机还没有账户时，先把币种存进本机再建账户（账户按它建），保存失败时把存的值恢复原样；
    /// 已经有账户（例如云端同步下来的）时账本币种以账户为准，不写。
    /// 账本存在哪里在账号那一步已经按用户的选择生效，这里不再改动。
    /// - Parameters:
    ///   - draft: 回答草稿。
    ///   - container: 应用持有的本地财务容器。
    ///   - defaults: 保存设置与完成标记的本机存储。
    ///   - locale: 解析余额与预填账户名称使用的语言环境。
    /// - Throws: 账户校验或保存失败。
    static func apply(
        _ draft: OnboardingDraft,
        container: ModelContainer,
        defaults: UserDefaults,
        locale: Locale
    ) throws {
        let accountDrafts = draft.hasCloudAccounts ? [] : draft.accounts.map { option in
            option.accountDraft(amountText: draft.balances[option.rawValue] ?? "", locale: locale)
        }
        let previousCurrency = defaults.string(forKey: BookkeepingCurrency.storageKey)
        var didWriteCurrency = false
        if !draft.hasCloudAccounts,
           let currencyCode = draft.currencyCode,
           BookkeepingCurrency.isSelectable(currencyCode),
           try container.makeManualSaveContext().fetchCount(FetchDescriptor<Account>()) == 0 {
            defaults.set(currencyCode, forKey: BookkeepingCurrency.storageKey)
            didWriteCurrency = true
        }
        do {
            try LocalAccountRepository(container: container, defaults: defaults).save(accountDrafts, locale: locale)
        } catch {
            // 保存失败：什么都不变，把本机存的币种恢复成原来的样子
            if didWriteCurrency {
                if let previousCurrency {
                    defaults.set(previousCurrency, forKey: BookkeepingCurrency.storageKey)
                } else {
                    defaults.removeObject(forKey: BookkeepingCurrency.storageKey)
                }
            }
            throw error
        }
        defaults.set(true, forKey: OnboardingStore.completedKey)
        defaults.removeObject(forKey: OnboardingStore.progressKey)
    }
}
