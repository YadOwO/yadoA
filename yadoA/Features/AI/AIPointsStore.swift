import Foundation
import Observation

/// 当前登录账号的 AI 点数：余额、各批点数的过期时刻、模型档位与每说一句扣的点数，供“我的”入口、AI 点数页和语音记账共用。
///
/// 模型档位（普通、精准）快捷语音和 AI 对话各选各的（见 `AIModelScope`），保存在本机，与账号无关；
/// 没选过时默认用精准（`AIModelTier.appDefault`）。每说一句扣的点数取这句所用档位的点数。
/// DeepSeek 是会员专属的：选之前先过一关（见 `gate(for:)`），会员到期或换了账号时先按精准发送，选择留着，条件恢复后接着用。
///
/// 余额以服务端为准，只保存在内存里：进入“我的”或 AI 点数页时刷新，语音记账得到响应后用服务端带回的余额就地更新。
/// 余额记着所属账号；刷新和语音回报都核对账号，换账号或退出登录后不会把旧账号的余额记到当前账号上。
/// 账号按“服务器地区:用户 ID”区分，同一个用户 ID 换了服务器地区也算换账号。
/// 每日签到的状态也在这里：进入“我的”或签到页时刷新，签到、打开礼包成功后直接用服务端返回的余额和批次更新，不再多发请求。
/// 签到状态里带着当前连签天数和还没开完的礼包；签到日历按月现查，不存在这里。
/// 签到引导（第一次在“我的”看到签到气泡时的说明）是否看过，按账号保存在本机。
/// 余额写入都编号：刷新在发起时取号，语音回报在响应回来时取号，晚到的旧刷新结果不再覆盖更新的余额。
///
/// “AI 记账说明”的同意状态也按账号保存在本机（见 `isAIProcessingConsented`），没同意的账号不能把内容发给 AI；
/// 换账号和退出登录时都保留。「帮忙改进 AI」的开关不在这里，见 `AIFeedbackStore`；这里只管打开它送的点数。
@Observable
final class AIPointsStore {
    /// 进行中的一次刷新及其所属账号。
    private struct RefreshRequest {
        /// 发起刷新时的账号键（`ServerRegion.accountKey(for:)`）。
        let owner: String

        /// 刷新任务。
        let task: Task<Void, Never>
    }

    /// 当前余额；未登录或还没取到时为 nil。
    private(set) var balance: Int?

    /// 各批未过期的点数，按过期时刻从早到晚；服务端没有返回时为空。
    private(set) var lots: [AICreditLot] = []

    /// 服务端的模型档位列表；还没取到时为 nil。与账号无关，换账号时保留。
    private(set) var tierList: AIModelTierList?

    /// 用户在本机为各入口选的模型档位；没选过的入口不在其中，用本 App 的默认档位（精准）。与账号无关，换账号时保留。
    private(set) var selectedTiers: [AIModelScope: AIModelTier]

    /// 在本机同意过“AI 记账说明”的账号，条目是“服务器地区:用户 ID”（见 `ServerRegion.accountKey(for:)`）。
    /// 按账号保存：同一台设备换账号时，新账号要重新同意；同一个用户 ID 换到另一套服务器时也要重新同意。
    private var aiProcessingConsentEntries: Set<String>

    /// 在本机同意过把内容发给 DeepSeek 的账号，条目和 `aiProcessingConsentEntries` 一样是“服务器地区:用户 ID”。
    private var deepSeekConsentEntries: Set<String>

    /// 服务端刚拒绝过会员专属档位的账号键（403 `MEMBERSHIP_REQUIRED`）：先退回精准，免得接着说的每一句都失败。
    /// 只存在内存里；用户重新选会员专属档位、或重开 App 后再试。
    private var membersOnlyRefusedOwner: String?

    /// 签到状态；未登录或还没拿到时为 nil。刷新失败时保留上一次拿到的，签到页不会因为一次网络抖动整页清空。
    private(set) var checkInStatus: AICheckInStatus?

    /// 是否正在签到；用来拦住重复点击。
    private(set) var isCheckingIn = false

    /// 是否正在打开礼包；用来拦住重复点击，免得年度礼包一次点击开掉两次。
    private(set) var isOpeningGift = false

    /// 签到状态被本机签到、开礼包或重置改写的次数；用来丢弃改写之前发出、改写之后才回来的刷新结果。刷新自己写入时不递增。
    private var checkInStatusVersion = 0

    /// 哪几个月的记账礼包还没领过；未登录、还没查到或没有记满的月份（不用查）时为 nil。
    private(set) var ledgerGiftStatus: AILedgerGiftStatus?

    /// 记账礼包状态被本机开礼包、409 或重置改写的次数；用来丢弃改写之前发出、改写之后才回来的刷新结果。刷新自己写入时不递增。
    private var ledgerGiftStatusVersion = 0

    /// 本机账本记满了天数的月份，`YYYY-MM`，从旧到新；由 `LedgerGiftRefresher` 算好交来。
    private(set) var ledgerGiftEarnedMonths: [String] = []

    /// 打开「帮忙改进 AI」送的点数领过没有；没登录、还没查到为 nil，这时界面先不写送多少点。
    private(set) var improveGift: AIImproveGiftStatus?

    /// 最近查的那个活动月份的封罐赠点；没登录、还没查到为 nil，这时界面不提送点。
    private var jarGift: AIJarGiftStatus?

    /// 在本机看过签到引导的账号。按账号保存：换个账号登录，第一次看到签到气泡时再说明一次。
    private var checkInGuideShownUserIDs: Set<String>

    /// 最近一次刷新余额失败的原因；刷新成功后清空。
    private(set) var failure: AIBillingAPIError?

    /// 进行中的刷新；同一账号同时发起的刷新共用这一次请求，换了账号则另起一次。
    private var refreshRequest: RefreshRequest?

    /// 当前余额所属的账号键（“服务器地区:用户 ID”）；与当前登录账号不一致时先清空再刷新。
    /// 带地区：两套服务器上复制过去的老账号用户 ID 相同，换地区登录后不能沿用另一套服务器的余额和签到状态。
    private var ownerKey: String?

    /// 下一次余额写入的序号；刷新发起时、语音回报写入时各取一个。
    private var nextWriteToken = 0

    /// 最近一次成功写入余额的序号；更早的结果晚到时丢弃。
    private var appliedWriteToken = 0

    /// 点数查询接口。
    private let api: AIBillingFetching

    /// 读取当前登录账号 ID 的动作；未登录时返回 nil。
    private let currentUserID: () -> String?

    /// 读取当前服务器地区的动作；“AI 记账说明”的同意和内存里的余额都按地区分开记。
    private let currentServerRegion: () -> ServerRegion

    /// 保存所选模型档位的本机偏好。
    private let defaults: UserDefaults

    /// 当前是否允许联网：中国大陆地区同意隐私政策之前为 false，此时刷新直接返回，不发请求。
    private let isNetworkAllowed: () -> Bool

    /// 创建点数状态。
    ///
    /// - Parameters:
    ///   - api: 点数查询接口。
    ///   - defaults: 保存所选模型档位的本机偏好；测试传入独立的存储。
    ///   - currentUserID: 读取当前登录账号 ID 的动作。
    ///   - currentServerRegion: 读取当前服务器地区的动作，默认读登录时存下的地区。
    ///   - isNetworkAllowed: 查询当前是否允许联网的动作，默认恒为允许。
    init(
        api: AIBillingFetching,
        defaults: UserDefaults = .standard,
        currentUserID: @escaping () -> String?,
        currentServerRegion: @escaping () -> ServerRegion = { ServerRegion.current },
        isNetworkAllowed: @escaping () -> Bool = { true }
    ) {
        self.api = api
        self.defaults = defaults
        self.currentUserID = currentUserID
        self.currentServerRegion = currentServerRegion
        self.isNetworkAllowed = isNetworkAllowed
        selectedTiers = AIModelScope.allCases.reduce(into: [:]) { result, scope in
            result[scope] = defaults.string(forKey: scope.storageKey).flatMap(AIModelTier.init(rawValue:))
        }
        aiProcessingConsentEntries = Set(defaults.stringArray(forKey: Self.aiProcessingConsentStorageKey) ?? [])
        deepSeekConsentEntries = Set(defaults.stringArray(forKey: Self.deepSeekConsentStorageKey) ?? [])
        // 旧版本的同意记录不再算数，顺手清掉
        for key in Self.retiredAIProcessingConsentStorageKeys {
            defaults.removeObject(forKey: key)
        }
        checkInGuideShownUserIDs = Set(defaults.stringArray(forKey: Self.checkInGuideStorageKey) ?? [])
    }

    /// 用登录状态创建：凭证取自 AI 服务的 access token，账号取 Logto 用户 ID。
    ///
    /// - Parameters:
    ///   - authStore: 全局登录状态。
    ///   - isNetworkAllowed: 查询当前是否允许联网的动作，默认恒为允许。
    convenience init(authStore: AuthStore, isNetworkAllowed: @escaping () -> Bool = { true }) {
        self.init(
            api: AIBillingAPI { try await authStore.accessTokenForAIService() },
            currentUserID: { authStore.userID },
            isNetworkAllowed: isNetworkAllowed
        )
    }

    /// 用户为某个入口选的档位，不管服务端是否还提供。
    ///
    /// - Parameter scope: 入口。
    /// - Returns: 所选档位；没选过时为 nil。
    func selectedTier(for scope: AIModelScope) -> AIModelTier? {
        selectedTiers[scope]
    }

    /// 某个入口的请求带的档位：用户选过的档位，没选过时为本 App 的默认档位（精准）。
    ///
    /// 这个档位服务端已停用、或当前账号用不了（见 `canUse(_:)`）时退回精准；精准也停用时为 nil，不带档位请求头，
    /// 由服务端按它的默认档位处理。还没取到档位列表时先按选的或默认的档位发送。
    ///
    /// - Parameter scope: 这句话从哪个入口发出。
    func requestTier(for scope: AIModelScope) -> AIModelTier? {
        let selectedTier = selectedTiers[scope] ?? .appDefault
        let preferredTier = canUse(selectedTier) ? selectedTier : .appDefault
        guard let tierList else { return preferredTier }
        if tierList.selectableTiers.contains(preferredTier) { return preferredTier }
        return tierList.selectableTiers.contains(.appDefault) ? .appDefault : nil
    }

    /// 界面上勾选的档位：这个入口实际使用的档位；不带档位请求头时为服务端的默认档位，客户端不认识它时为 nil。
    ///
    /// - Parameter scope: 入口。
    func displayTier(for scope: AIModelScope) -> AIModelTier? {
        requestTier(for: scope) ?? tierList.flatMap { AIModelTier(rawValue: $0.defaultTier) }
    }

    /// 这个入口每说一句扣的点数，即实际使用档位的每轮点数；还没取到档位列表时为 nil。
    ///
    /// - Parameter scope: 入口。
    func pointsPerTurn(for scope: AIModelScope) -> Int? {
        guard let tierList else { return nil }
        return tierList.pointsPerTurn(for: requestTier(for: scope)?.rawValue ?? tierList.defaultTier)
    }

    /// 截图记账每张扣的点数，由服务端单独定，和用户选的模型无关；还没取到档位列表时为 nil。
    ///
    /// 价格随时可能调整，显示前先 `refresh()`，不要写死、也不要存下来。旧版服务端没单独给时，按快捷语音所用档位的点数。
    var pointsPerScreenshot: Int? {
        tierList?.screenshotPointsPerTurn ?? pointsPerTurn(for: .quickVoice)
    }

    /// 为某个入口选择模型档位并保存在本机，不影响另一个入口；从下一句话开始生效，正在处理的一句沿用开始时的档位。
    ///
    /// - Parameters:
    ///   - tier: 用户选的档位。
    ///   - scope: 入口。
    func selectTier(_ tier: AIModelTier, for scope: AIModelScope) {
        if isMembersOnly(tier) {
            // 用户又选了一次，之前被拒的不再算数，下一句重新问服务端
            membersOnlyRefusedOwner = nil
        }
        selectedTiers[scope] = tier
        defaults.set(tier.rawValue, forKey: scope.storageKey)
    }

    // MARK: - 会员专属的档位

    /// 读取当前账号能不能用会员专属档位的动作；由根视图接上 `MembershipStore.membersOnlyAccess`。没接上时一律按不是会员处理。
    @ObservationIgnored var membersOnlyAccess: () -> AIMembersOnlyAccess = { .notMember }

    /// 某个档位是不是会员专属；还没取到档位列表时 DeepSeek 按会员专属算。
    ///
    /// - Parameter tier: 档位。
    func isMembersOnly(_ tier: AIModelTier) -> Bool {
        tierList?.isMembersOnly(tier) ?? (tier == .deepseek)
    }

    /// 用户点了某个档位，选中之前还要过哪一关：先看会员，再看要不要同意把内容发给 DeepSeek。
    ///
    /// - Parameter tier: 用户点的档位。
    func gate(for tier: AIModelTier) -> AIModelTierGate {
        if isMembersOnly(tier) {
            switch membersOnlyAccess() {
            case .member: break
            case .notMember: return .membership
            case .otherAccount: return .memberAccount
            }
        }
        return tier == .deepseek && !isDeepSeekConsented ? .consent : .open
    }

    /// 现在发一句话能不能用这个档位；不能时按精准发送。
    ///
    /// - Parameter tier: 档位。
    private func canUse(_ tier: AIModelTier) -> Bool {
        guard gate(for: tier) == .open else { return false }
        return !isMembersOnly(tier) || membersOnlyRefusedOwner == nil || membersOnlyRefusedOwner != currentOwnerKey()
    }

    /// 服务端说当前账号不是会员，用不了会员专属的档位：之后先按精准发送，用户重新选它时再试。未登录时不做任何事。
    func noteMembersOnlyRefused() {
        membersOnlyRefusedOwner = currentOwnerKey()
    }

    /// 保存已同意把内容发给 DeepSeek 的账号的本机偏好键；以后接收方变了就换新键，重新征得同意。
    static let deepSeekConsentStorageKey = "ai.deepSeekConsentUserIDs.2026-12"

    /// 当前账号能不能把内容发给 DeepSeek。
    ///
    /// 大陆的内容直接发给深度求索。1.8 起“AI 记账说明”里就写明了它，同意时一起记下，之后选 DeepSeek 不再问；
    /// 以前同意的说明里没有它，或者是在导入账单那张卡上同意的，第一次选 DeepSeek 时补问一次。
    /// 其他地区仍经 OpenRouter 转发，接收方没变，“AI 记账说明”已经包含，不另问。
    var isDeepSeekConsented: Bool {
        guard currentServerRegion() == .mainland else { return true }
        guard let owner = currentOwnerKey() else { return false }
        return deepSeekConsentEntries.contains(owner)
    }

    /// 记下当前账号同意把内容发给 DeepSeek；未登录时不做任何事。
    func grantDeepSeekConsent() {
        guard let owner = currentOwnerKey() else { return }
        deepSeekConsentEntries.insert(owner)
        defaults.set(deepSeekConsentEntries.sorted(), forKey: Self.deepSeekConsentStorageKey)
    }

    /// 撤回当前账号对 DeepSeek 的同意：撤回“AI 记账说明”时一起撤，再选 DeepSeek 时重新问。
    private func revokeDeepSeekConsent() {
        guard let owner = currentOwnerKey(), deepSeekConsentEntries.remove(owner) != nil else { return }
        defaults.set(deepSeekConsentEntries.sorted(), forKey: Self.deepSeekConsentStorageKey)
    }

    // MARK: - 同意状态

    /// 保存已同意“AI 记账说明”的账号的本机偏好键。
    ///
    /// 键名带版本：第三方信息共享清单新增了模型服务商（2026-12 起中国大陆以外的账号改用 OpenRouter），
    /// 按隐私政策要在下次使用 AI 前重新征得同意，所以换了新键，之前的同意不再算数。以后再新增接收方时同样换键，
    /// 并把旧键加进 `retiredAIProcessingConsentStorageKeys`。新键里的条目是“服务器地区:用户 ID”，旧键里只有用户 ID。
    static let aiProcessingConsentStorageKey = "ai.processingConsentUserIDs.2026-12"

    /// 已作废的同意记录键；启动时删掉，不再读取。
    static let retiredAIProcessingConsentStorageKeys = ["ai.processingConsentUserIDs"]

    /// 读取未登录试用 AI 时所连服务器地区的动作；由根导航接上 `GuestAITrialStore.region`。
    /// 没接上时返回 nil，未登录一律按没同意处理。
    @ObservationIgnored var guestServerRegion: () -> ServerRegion? = { nil }

    /// 当前账号是否同意了“AI 记账说明”；未登录时看本机未登录试用的同意（`ServerRegion.guestAccountKey`）。
    ///
    /// 按“服务器地区:用户 ID”记：两套服务器的说明写的接收方和处理地点不同（广州只发境内服务商，美国发 OpenRouter），
    /// 而 2026-12-03 复制到两边的老账号用户 ID 相同；只按用户 ID 记，在一边同意的说明会被当成另一边也同意了。
    /// 未登录时记在“地区:guest”下，登录后换成账号自己的键，要重新同意。
    var isAIProcessingConsented: Bool {
        guard let entry = aiProcessingConsentEntry() else { return false }
        return aiProcessingConsentEntries.contains(entry)
    }

    /// 同意或撤回当前账号（未登录时为本机的未登录试用）的“AI 记账说明”，从下一次使用 AI 开始生效。
    ///
    /// - Parameters:
    ///   - isConsented: 用户是否同意。
    ///   - includingDeepSeek: 用户看到的说明里是否写明了选 DeepSeek 时会发给深度求索；写了就一起记下，之后选它不再问。
    ///     没写的入口（导入账单）不能传 true。只在大陆有用，撤回时不管传什么都一起撤。
    func setAIProcessingConsented(_ isConsented: Bool, includingDeepSeek: Bool = false) {
        guard let entry = aiProcessingConsentEntry() else { return }
        if isConsented {
            aiProcessingConsentEntries.insert(entry)
            if includingDeepSeek, currentServerRegion() == .mainland {
                grantDeepSeekConsent()
            }
        } else {
            aiProcessingConsentEntries.remove(entry)
            revokeDeepSeekConsent()
        }
        defaults.set(aiProcessingConsentEntries.sorted(), forKey: Self.aiProcessingConsentStorageKey)
    }

    /// 余额是否已经不够这个入口说一句；还不知道每轮点数时按 1 点判断，余额未知时不算用完。
    ///
    /// - Parameter scope: 入口。
    func isExhausted(for scope: AIModelScope) -> Bool {
        guard let balance else { return false }
        return balance < (pointsPerTurn(for: scope) ?? 1)
    }

    /// 余额不够这个入口所用档位说一句，但够换用扣点更少的可选档位：此时点数并没有用完，界面提示切换档位。
    /// 不是会员时不算会员专属的档位，免得提示换模型、点进去却要先开会员。
    ///
    /// - Parameter scope: 入口。
    func canAffordCheaperTier(for scope: AIModelScope) -> Bool {
        guard isExhausted(for: scope), let balance, let tierList else { return false }
        return tierList.selectableTiers.contains { tier in
            guard let pointsPerTurn = tierList.pointsPerTurn(for: tier.rawValue) else { return false }
            guard !isMembersOnly(tier) || membersOnlyAccess() == .member else { return false }
            return pointsPerTurn <= balance
        }
    }

    /// 按当前余额用某个档位还能说几句，供模型选择页比较各档位；追问的回答也算一句。
    ///
    /// - Parameter tier: 档位。
    /// - Returns: 余额能覆盖的句数，不够一句时为 0；余额或该档位点数未知、或该档位不扣点时为 nil。
    func turnsLeft(for tier: AIModelTier) -> Int? {
        guard let balance, let pointsPerTurn = tierList?.pointsPerTurn(for: tier.rawValue), pointsPerTurn > 0 else {
            return nil
        }
        return max(balance, 0) / pointsPerTurn
    }

    /// 是否该向用户提供签到：已拿到状态且今天还没签。
    var shouldOfferCheckIn: Bool {
        checkInStatus.map { !$0.checkedIn } ?? false
    }

    /// 还没开完的礼包：签到得到的按发放先后，记账礼包排在最后；状态没拿到时为空。
    var unopenedGifts: [AICheckInGift] {
        (checkInStatus?.gifts.filter { !$0.isFinished } ?? []) + [ledgerGift].compactMap(\.self)
    }

    /// 现在能开的记账礼包：本机记满了、服务端也没领过的月份；两个月都能开时先给早的那个。
    var ledgerGift: AICheckInGift? {
        guard let ledgerGiftStatus else { return nil }
        return ledgerGiftEarnedMonths.first { ledgerGiftStatus.openableMonths.contains($0) }
            .map { LedgerGift.gift(month: $0) }
    }

    /// 保存看过签到引导的账号的本机偏好键。
    private static let checkInGuideStorageKey = "ai.checkInGuideShownUserIDs"

    /// 当前账号是否还没看过签到引导；未登录时为 false。
    var shouldShowCheckInGuide: Bool {
        guard let userID = currentUserID() else { return false }
        return !checkInGuideShownUserIDs.contains(userID)
    }

    /// 记下当前账号已看过签到引导，之后不再弹出；未登录时不做任何事。
    func markCheckInGuideShown() {
        guard let userID = currentUserID() else { return }
        checkInGuideShownUserIDs.insert(userID)
        defaults.set(checkInGuideShownUserIDs.sorted(), forKey: Self.checkInGuideStorageKey)
    }

    /// 开发测试用：让当前账号重新看一次签到引导，回到“我的”页、签到气泡出现时再弹出；未登录时不做任何事。
    /// 只有 dev 包的「开发」页调用。
    func resetCheckInGuide() {
        guard let userID = currentUserID() else { return }
        checkInGuideShownUserIDs.remove(userID)
        defaults.set(checkInGuideShownUserIDs.sorted(), forKey: Self.checkInGuideStorageKey)
    }

    /// 是否正在刷新余额。
    var isRefreshing: Bool {
        refreshRequest != nil
    }

    /// 还有剩余、尚未到期的各批点数，按过期时间从早到晚，永不过期的（买来的点数）排在最后；没有余额或服务端没有返回批次时为空。
    ///
    /// - Parameter now: 当前时间，测试可注入；已到期但还没刷新掉的批次不算。
    /// - Returns: 未过期的批次。
    func activeLots(now: Date = .now) -> [AICreditLot] {
        guard let balance, balance > 0 else { return [] }
        return lots.filter { lot in
            guard lot.points > 0 else { return false }
            guard let expiresAt = lot.expiresAt else { return true }
            return expiresAt > now
        }
    }

    /// 最早过期、还有剩余的一批点数；永不过期的批次不算。没有余额、服务端没有返回批次或只剩买来的点数时为 nil。
    ///
    /// - Parameter now: 当前时间，测试可注入；已到期但还没刷新掉的批次不算。
    /// - Returns: 最近一批要过期的点数。
    func nextExpiringLot(now: Date = .now) -> AICreditLot? {
        activeLots(now: now).first { $0.expiresAt != nil }
    }

    /// 从服务端刷新余额，同时重新查模型档位列表。
    ///
    /// 未登录时立即清空余额。同一账号正在刷新时等这一次结束，不重复请求：从“我的”快速点进 AI 点数页时，
    /// 明细要等钱包建好（含新用户赠送）再查。正在刷新的是别的账号时另起一次，旧账号的结果回来后丢弃。
    func refresh() async {
        guard isNetworkAllowed() else { return }
        guard let owner = currentOwnerKey() else {
            clearBalance()
            return
        }
        adopt(owner)
        if let refreshRequest, refreshRequest.owner == owner {
            await refreshRequest.task.value
            return
        }
        let writeToken = beginWrite()
        let task = Task { await performRefresh(for: owner, writeToken: writeToken) }
        refreshRequest = RefreshRequest(owner: owner, task: task)
        await task.value
        // 等待期间可能已为另一个账号另起刷新，只清掉自己这一次
        if refreshRequest?.task == task {
            refreshRequest = nil
        }
    }

    /// 刷新签到状态；未登录时把签到状态和记账礼包状态一起清空。失败时保留上一次拿到的状态，不影响余额和 `failure`。
    func refreshCheckInStatus() async {
        guard isNetworkAllowed() else { return }
        guard let owner = currentOwnerKey() else {
            checkInStatus = nil
            ledgerGiftStatus = nil
            ledgerGiftEarnedMonths = []
            return
        }
        adopt(owner)
        let version = checkInStatusVersion
        do {
            let status = try await api.fetchCheckInStatus()
            // 请求期间本机签到、开礼包或重置改写过状态时，这份结果是改写之前的，丢掉
            if isCurrentOwner(owner), checkInStatusVersion == version {
                checkInStatus = status
            }
        } catch {
            // 失败时保留上一次的状态；换账号时 adopt 已经清空过，不会留下别人的
        }
    }

    /// 每日签到。成功时用服务端返回的余额更新，并把新一批点数按过期时间插入批次；今天已签过时不追加批次，改为重新拉一次钱包。
    /// 签到状态换成已签，连签天数取返回值，这次得到的礼包追加到待开列表；补签卡换成签到后剩的张数，今天不能再用。
    ///
    /// 要用补签卡但服务端说用不了（另一台设备刚改了状态、跨过了零点）时这次没有签到：重新拉一次签到状态，
    /// 界面按最新情况让用户再点一次，余额不变。
    ///
    /// - Parameter useCard: 是否用补签卡保住昨天，由用户在签到前的弹窗里选择。
    /// - Returns: 签到结果；失败时为对应错误，余额不变。
    func checkIn(useCard: Bool = false) async -> Result<AICheckInResult, AIBillingAPIError> {
        guard let owner = currentOwnerKey() else { return .failure(.notSignedIn) }
        guard !isCheckingIn else { return .failure(.invalidContract) }
        adopt(owner)
        isCheckingIn = true
        defer { isCheckingIn = false }
        do {
            let result = try await api.checkIn(useCard: useCard)
            guard isCurrentOwner(owner) else { return .success(result) }
            noteAppliedWrite(beginWrite())
            balance = result.balance
            failure = nil
            if !result.isDuplicate {
                insertGrantLot(
                    points: result.points,
                    reason: AICreditEntry.dailyCheckInReason,
                    createdAt: result.createdAt,
                    expiresAt: result.expiresAt
                )
            }
            let previous = checkInStatus
            // 同一个礼包以返回的为准（当天重复签到带回的打开次数是最新的），新得到的追加在后面
            var gifts = (previous?.gifts ?? []).map { gift in
                result.gifts.first { $0.id == gift.id } ?? gift
            }
            for gift in result.gifts where !gifts.contains(where: { $0.id == gift.id }) {
                gifts.append(gift)
            }
            checkInStatusVersion += 1
            checkInStatus = AICheckInStatus(
                date: result.date,
                checkedIn: true,
                checkIn: AICheckInRecord(
                    points: result.points,
                    streak: result.streak,
                    createdAt: result.createdAt,
                    expiresAt: result.expiresAt
                ),
                minPoints: previous?.minPoints ?? result.points,
                maxPoints: previous?.maxPoints ?? result.points,
                validHours: previous?.validHours,
                streak: result.streak,
                firstCheckInDate: previous?.firstCheckInDate ?? result.date,
                gifts: gifts.filter { !$0.isFinished },
                giftTiers: previous?.giftTiers ?? [],
                protection: previous?.protection?.afterCheckIn(cardsLeft: result.cardsLeft)
            )
            if result.isDuplicate {
                await refresh()
            }
            return .success(result)
        } catch {
            let apiError = error as? AIBillingAPIError ?? .network
            if apiError == .checkInProtectionUnavailable, isCurrentOwner(owner) {
                await refreshCheckInStatus()
            }
            return .failure(apiError)
        }
    }

    /// 打开一次礼包，开的是它的下一次（`nextSeq`）；记账礼包走自己的接口。
    ///
    /// 成功时用服务端返回的余额更新，把这次的点数按过期时间插入批次，并更新待开列表（开完的移除，年度礼包开过一次的留着）。
    /// 这一次早已开过（网络重发）时不在本机写余额和批次，改为重新拉一次钱包。礼包不存在或状态已变时重新拉签到状态，界面按最新列表显示。
    ///
    /// - Parameter gift: 要打开的礼包。
    /// - Returns: 打开结果；失败时为对应错误，余额不变。
    func openGift(_ gift: AICheckInGift) async -> Result<AICheckInGiftOpenResult, AIBillingAPIError> {
        guard let owner = currentOwnerKey() else { return .failure(.notSignedIn) }
        guard !isOpeningGift, !gift.isFinished else { return .failure(.invalidContract) }
        adopt(owner)
        isOpeningGift = true
        defer { isOpeningGift = false }
        if gift.tier == .ledger {
            return await openLedgerGift(gift, owner: owner)
        }
        do {
            let result = try await api.openCheckInGift(id: gift.id, seq: gift.nextSeq)
            guard isCurrentOwner(owner) else { return .success(result) }
            if let checkInStatus {
                let gifts = checkInStatus.gifts.map { $0.id == result.gift.id ? result.gift : $0 }
                checkInStatusVersion += 1
                self.checkInStatus = checkInStatus.replacingGifts(gifts)
            }
            await applyGiftGrant(result)
            return .success(result)
        } catch {
            let apiError = error as? AIBillingAPIError ?? .network
            // 404、409 都映射成 invalidContract：礼包已被别的设备开过或不存在，重新拉一次列表；网络错误不拉，免得把列表清空
            if apiError == .invalidContract, isCurrentOwner(owner) {
                await refreshCheckInStatus()
            }
            return .failure(apiError)
        }
    }

    /// 换上本机记满了天数的月份，需要时查一次服务端哪几个月还没领过。
    ///
    /// 没有记满的月份时不发请求；查到过、记满的月份也没变时不重复查。查询失败时不改状态，下次再查。
    /// 等待期间本机开礼包、409 或重置改写过礼包状态时，这次结果丢弃。
    ///
    /// - Parameter earnedMonths: 本机账本记满了天数的月份，`YYYY-MM`，从旧到新。
    func refreshLedgerGift(earnedMonths: [String]) async {
        guard isNetworkAllowed(), let owner = currentOwnerKey() else { return }
        adopt(owner)
        guard !earnedMonths.isEmpty else {
            ledgerGiftEarnedMonths = []
            return
        }
        guard ledgerGiftStatus == nil || ledgerGiftEarnedMonths != earnedMonths else { return }
        let version = ledgerGiftStatusVersion
        guard let status = try? await api.fetchLedgerGiftStatus(),
              isCurrentOwner(owner),
              ledgerGiftStatusVersion == version
        else { return }
        ledgerGiftStatus = status
        ledgerGiftEarnedMonths = earnedMonths
    }

    /// 打开记账礼包。成功时更新余额和批次，这个月的不再列为能开；早已开过（网络重发、别的设备开的）时改为重新拉一次钱包。
    ///
    /// - Parameters:
    ///   - gift: 要打开的记账礼包，月份在 `checkInDate` 里。
    ///   - owner: 发起时的账号键。
    /// - Returns: 换算成和签到礼包一样的打开结果，开礼包的整屏直接用。
    private func openLedgerGift(
        _ gift: AICheckInGift,
        owner: String
    ) async -> Result<AICheckInGiftOpenResult, AIBillingAPIError> {
        do {
            let result = try await api.openLedgerGift(month: gift.checkInDate)
            let opened = AICheckInGiftOpenResult(
                gift: LedgerGift.gift(month: result.month, isOpened: true),
                seq: 1,
                points: result.points,
                isDuplicate: result.isDuplicate,
                balance: result.balance,
                createdAt: result.createdAt,
                expiresAt: result.expiresAt
            )
            guard isCurrentOwner(owner) else { return .success(opened) }
            ledgerGiftStatusVersion += 1
            if let status = ledgerGiftStatus {
                ledgerGiftStatus = AILedgerGiftStatus(
                    openableMonths: status.openableMonths.filter { $0 != result.month },
                    validDays: status.validDays
                )
            }
            await applyGiftGrant(opened)
            return .success(opened)
        } catch {
            let apiError = error as? AIBillingAPIError ?? .network
            // 409：这个月的已经开不了了，清掉状态，下次重新查
            if apiError == .invalidContract, isCurrentOwner(owner) {
                ledgerGiftStatusVersion += 1
                ledgerGiftStatus = nil
            }
            return .failure(apiError)
        }
    }

    /// 礼包开出的点数入账：用服务端返回的余额，把这一批插进批次；这一次早就入过账时改为重新拉一次钱包。
    ///
    /// - Parameter result: 打开结果。
    private func applyGiftGrant(_ result: AICheckInGiftOpenResult) async {
        if result.isDuplicate {
            // 这一次早就入过账：本机批次里有没有它说不准，余额和批次都交给刷新；
            // 这里不登记写入，免得把正在进行的刷新当成过期结果丢掉
            await refresh()
        } else {
            noteAppliedWrite(beginWrite())
            balance = result.balance
            failure = nil
            insertGrantLot(
                points: result.points,
                reason: result.gift.tier.entryReason,
                createdAt: result.createdAt,
                expiresAt: result.expiresAt
            )
        }
    }

    // MARK: - 「帮忙改进 AI」的赠点

    /// 打开开关现在能送几点；领过了、还没查到时为 nil，界面就不写送点。
    var improveGiftPoints: Int? {
        guard let improveGift, !improveGift.isClaimed else { return nil }
        return improveGift.points
    }

    /// 查「帮忙改进 AI」的赠点领过没有；查到过就不再查，查不到时不改状态。
    func refreshImproveGift() async {
        guard isNetworkAllowed(), let owner = currentOwnerKey() else { return }
        adopt(owner)
        guard improveGift == nil, let status = try? await api.fetchImproveGiftStatus(), isCurrentOwner(owner) else { return }
        improveGift = status
    }

    /// 打开「帮忙改进 AI」后领赠点；每个账号只送一次，领过时不重复入账。
    ///
    /// - Returns: 这次送的点数；早就领过为 0，没领成为 nil（下次打开 AI 点数页时会再领）。
    func claimImproveGift() async -> Int? {
        guard isNetworkAllowed(), let owner = currentOwnerKey() else { return nil }
        adopt(owner)
        guard let result = try? await api.claimImproveGift() else { return nil }
        guard isCurrentOwner(owner) else { return result.isDuplicate ? 0 : result.points }
        improveGift = AIImproveGiftStatus(isClaimed: true, points: improveGift?.points ?? result.points)
        guard !result.isDuplicate else { return 0 }
        noteAppliedWrite(beginWrite())
        balance = result.balance
        failure = nil
        insertGrantLot(
            points: result.points,
            reason: AICreditEntry.improveGiftReason,
            createdAt: .now,
            expiresAt: result.expiresAt
        )
        return result.points
    }

    // MARK: - 封罐赠点

    /// 某个活动月份的封罐赠点；没登录、还没查到时为 nil。
    ///
    /// - Parameter month: 哪个活动月份，`YYYY-MM`。
    func jarGiftStatus(month: String) -> AIJarGiftStatus? {
        jarGift?.month == month ? jarGift : nil
    }

    /// 查封罐赠点。领过了、已经能领的不再查；还没到时间的下次进来再查一次。查不到时不改状态。
    ///
    /// - Parameter month: 哪个活动月份，`YYYY-MM`。
    func refreshJarGift(month: String) async {
        guard isNetworkAllowed(), let owner = currentOwnerKey() else { return }
        adopt(owner)
        if let known = jarGiftStatus(month: month), known.isClaimed || known.isOpen { return }
        guard let status = try? await api.fetchJarGiftStatus(month: month),
              isCurrentOwner(owner),
              // 等的时候已经领到了：这次查到的是领之前的
              jarGiftStatus(month: month)?.isClaimed != true
        else { return }
        jarGift = status
    }

    /// 领封罐赠点，罐子封好了才调用；每个账号每个活动只送一次。
    ///
    /// 早就领过（上次领到了但没收到回复、别的设备领的）也按领到算，余额重新拉一次，不在本机重复加。
    ///
    /// - Parameter month: 哪个活动月份，`YYYY-MM`。
    /// - Returns: 送的点数；没领成时为对应错误，可以再点一次。
    func claimJarGift(month: String) async -> Result<Int, AIBillingAPIError> {
        guard isNetworkAllowed() else { return .failure(.network) }
        guard let owner = currentOwnerKey() else { return .failure(.notSignedIn) }
        adopt(owner)
        do {
            let result = try await api.claimJarGift(month: month)
            guard isCurrentOwner(owner) else { return .success(result.points) }
            jarGift = jarGiftStatus(month: month)?.claimed
            if result.isDuplicate {
                await refresh()
            } else {
                noteAppliedWrite(beginWrite())
                balance = result.balance
                failure = nil
                insertGrantLot(
                    points: result.points,
                    reason: AICreditEntry.jarGiftReason,
                    createdAt: .now,
                    expiresAt: result.expiresAt
                )
            }
            return .success(result.points)
        } catch {
            let apiError = error as? AIBillingAPIError ?? .network
            // 已经结束了（409）：清掉状态，不再写能领
            if apiError == .invalidContract, isCurrentOwner(owner) { jarGift = nil }
            return .failure(apiError)
        }
    }

    /// 开发测试用：在服务端清空当前账号的签到、礼包和打开记录，再补出截至昨天的连签；成功后换上重置后的签到状态并刷新余额。
    ///
    /// 只有 dev 环境的服务端开放这个接口，只有 dev 包的「开发」页调用。已入账的点数保留，补连签时服务端另发 1 点。
    /// 正在签到或开礼包时不重置，免得动画中途状态被换掉。
    ///
    /// - Parameter options: 补几天连签（0 为清空、像从没签过；N 为今天签到就是第 N+1 天）、昨天是否漏签、本月的补签卡是否已用。
    /// - Returns: 重置后的签到状态；失败时为对应错误，本机状态不变。
    func resetCheckInForTesting(_ options: AICheckInResetOptions) async -> Result<AICheckInStatus, AIBillingAPIError> {
        guard isNetworkAllowed() else { return .failure(.network) }
        guard let owner = currentOwnerKey() else { return .failure(.notSignedIn) }
        guard !isCheckingIn, !isOpeningGift else { return .failure(.invalidContract) }
        adopt(owner)
        do {
            let status = try await api.resetCheckInForTesting(options)
            guard isCurrentOwner(owner) else { return .success(status) }
            checkInStatusVersion += 1
            checkInStatus = status
            // 服务端顺带清掉了记账礼包的打开记录，重新查
            ledgerGiftStatusVersion += 1
            ledgerGiftStatus = nil
            // 「帮忙改进 AI」和封罐的赠点也能再领一次
            improveGift = nil
            jarGift = nil
            await refresh()
            return .success(status)
        } catch {
            return .failure(error as? AIBillingAPIError ?? .network)
        }
    }

    /// 查询某个月的签到日历；签到页按月现查，不缓存在这里。
    ///
    /// - Parameter month: 月份，`YYYY-MM`。
    /// - Returns: 这个月的签到日历；不允许联网、未登录或查询失败时为对应错误。
    func fetchCheckInMonth(_ month: String) async -> Result<AICheckInMonth, AIBillingAPIError> {
        guard isNetworkAllowed() else { return .failure(.network) }
        guard currentUserID() != nil else { return .failure(.notSignedIn) }
        do {
            return .success(try await api.fetchCheckInHistory(month: month))
        } catch {
            return .failure(error as? AIBillingAPIError ?? .network)
        }
    }

    /// 为一次 AI 请求准备余额回报：记下发起请求时的账号，响应回来时已换账号或已退出登录就丢弃。
    ///
    /// 写入序号在响应回来时才取：服务端在一轮快结束时才结算扣点（点数不足的 402 也是当场查的余额），
    /// 带回的余额比请求期间发起的刷新读到的更新；按请求发起时取号，会被期间完成的刷新压住，显示扣点前的旧余额。
    ///
    /// - Returns: 用服务端带回的余额（扣点后的响应头，或点数不足时错误详情里的余额）就地更新的动作。
    func balanceReporter() -> (Int) -> Void {
        guard let requestOwner = currentOwnerKey() else { return { _ in } }
        return { [weak self] newBalance in
            guard let self, self.currentOwnerKey() == requestOwner else { return }
            self.adopt(requestOwner)
            self.noteAppliedWrite(self.beginWrite())
            self.applyReportedBalance(newBalance)
        }
    }

    /// 创建与本状态共用接口的流水分页，供点数明细页使用。
    ///
    /// - Returns: 新的流水分页，尚未加载。
    func makeEntryFeed() -> AICreditEntryFeed {
        AICreditEntryFeed(api: api)
    }

    /// 实际执行一次刷新：失败时保留已有余额并记下原因；等待期间换了账号、退出登录，或已有更新的余额写入时丢弃结果。
    ///
    /// - Parameters:
    ///   - owner: 发起刷新时的账号键（`ServerRegion.accountKey(for:)`）。
    ///   - writeToken: 这次刷新的写入序号。
    private func performRefresh(for owner: String, writeToken: Int) async {
        // 档位列表不调用模型、不扣点，每次都重新查，服务端停用或恢复档位后跟着更新；与余额并行，不拖慢明细加载
        async let latestTierList = fetchTierList()
        do {
            let wallet = try await api.fetchWallet()
            if isCurrentOwner(owner), canApplyWrite(writeToken) {
                noteAppliedWrite(writeToken)
                balance = wallet.balance
                lots = wallet.lots
                failure = nil
            }
        } catch {
            if isCurrentOwner(owner), canApplyWrite(writeToken) {
                failure = error as? AIBillingAPIError ?? .network
            }
        }

        // 这次没取到时沿用上次的档位列表；从没取到过时不显示档位选择，说明文案改用不带数字的说法、是否用完按 1 点判断，不算刷新失败
        if let tiers = await latestTierList {
            tierList = tiers
        }
    }

    /// 查询模型档位列表。
    ///
    /// - Returns: 档位列表；查询失败时为 nil。
    private func fetchTierList() async -> AIModelTierList? {
        try? await api.fetchModelTiers()
    }

    /// 把签到或礼包新入账的一批点数按过期时间插入批次，与服务端钱包的排序一致；下次刷新再以服务端为准。
    ///
    /// - Parameters:
    ///   - points: 入账点数。
    ///   - reason: 流水的原因标签，例如每日签到、某档礼包。
    ///   - createdAt: 入账时刻。
    ///   - expiresAt: 过期时刻。
    private func insertGrantLot(points: Int, reason: String?, createdAt: Date, expiresAt: Date) {
        let lot = AICreditLot(
            points: points,
            expiresAt: expiresAt,
            originalPoints: points,
            kind: .grant,
            reason: reason,
            product: AIBillingAPI.product,
            createdAt: createdAt
        )
        // 永不过期的批次（expiresAt 为 nil）排在最后，新的一批插在它们前面
        let index = lots.firstIndex { existing in
            guard let existingExpiry = existing.expiresAt else { return true }
            return existingExpiry > expiresAt
        } ?? lots.endIndex
        lots.insert(lot, at: index)
    }

    /// 用语音记账带回的余额更新；余额减少时按服务端“先用最早过期的”规则同步扣减各批点数，下次刷新再以服务端为准。
    ///
    /// - Parameter newBalance: 服务端结算后的余额。
    private func applyReportedBalance(_ newBalance: Int) {
        if let balance, newBalance < balance {
            var remaining = balance - newBalance
            lots = lots.compactMap { lot in
                guard remaining > 0 else { return lot }
                let used = min(lot.points, remaining)
                remaining -= used
                return lot.points > used ? lot.withPoints(lot.points - used) : nil
            }
        }
        balance = newBalance
        failure = nil
    }

    /// 当前登录账号的账号键：服务器地区加用户 ID（`ServerRegion.accountKey(for:)`）；未登录时为 nil。
    private func currentOwnerKey() -> String? {
        currentUserID().map { currentServerRegion().accountKey(for: $0) }
    }

    /// “AI 记账说明”的同意记在哪个键下：已登录是账号键，未登录是未登录试用所在地区的 `guestAccountKey`；地区未知时为 nil。
    private func aiProcessingConsentEntry() -> String? {
        currentOwnerKey() ?? guestServerRegion()?.guestAccountKey
    }

    /// 余额是否仍属于这个账号，且它仍是当前登录账号（同一套服务器上的）。
    ///
    /// - Parameter owner: 发起请求时的账号键。
    private func isCurrentOwner(_ owner: String) -> Bool {
        ownerKey == owner && currentOwnerKey() == owner
    }

    /// 登记一次即将写入余额的操作。
    ///
    /// - Returns: 本次写入的序号，比之前的都大。
    private func beginWrite() -> Int {
        nextWriteToken += 1
        return nextWriteToken
    }

    /// 这次写入是否还能覆盖当前余额。
    ///
    /// - Parameter token: `beginWrite()` 返回的序号。
    /// - Returns: 没有更新的写入已经生效时为 true。
    private func canApplyWrite(_ token: Int) -> Bool {
        token >= appliedWriteToken
    }

    /// 记下这次写入已生效。
    ///
    /// - Parameter token: 已生效的写入序号。
    private func noteAppliedWrite(_ token: Int) {
        appliedWriteToken = token
    }

    /// 切到指定账号；与当前余额所属账号不同（含同一个用户 ID 换了服务器地区）时先清空旧余额。
    ///
    /// - Parameter owner: 当前登录账号的账号键。
    private func adopt(_ owner: String) {
        guard ownerKey != owner else { return }
        clearBalance()
        ownerKey = owner
    }

    /// 清空与账号相关的状态；模型档位列表与所选档位与账号无关，保留。
    private func clearBalance() {
        balance = nil
        lots = []
        failure = nil
        checkInStatus = nil
        ledgerGiftStatus = nil
        ledgerGiftEarnedMonths = []
        improveGift = nil
        jarGift = nil
        isCheckingIn = false
        isOpeningGift = false
        ownerKey = nil
    }
}
