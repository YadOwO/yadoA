import Foundation
import Observation

/// 谁在看公告：登录的账号和对应的网络接口。
struct AnnouncementAudience {
    /// 当前登录账号的账号键「服务器地区:用户 ID」（`ServerRegion.accountKey(for:)`）；没登录时为 nil。
    ///
    /// 两套服务器的老账号用户 ID 相同，所以要带地区；只用来区分本机的记录，不发给服务器。
    let userID: String?

    /// 网络接口。
    let api: any AnnouncementFetching
}

/// 公告的全局状态：每次打开 App 看一次有没有该弹的，记下看过哪些，把看到了、点了什么报给 yado_hub。
///
/// - **一次打开最多弹一条**；弹过公告，这次就不再弹「发现新版本」和截图记账介绍（`hasPresentedThisVisit`）；
/// - 普通公告弹出来就算看过，不再弹；带礼物的没领时隔天再提醒，一共最多弹 `giftPresentationLimit` 次；
/// - 新功能只弹给更新上来的老用户：公告的最低版本要比这台设备第一次用的版本新；
/// - 看过哪些只记在本机，不发给服务器；登录用户「看到了、点了什么」会报给服务器，没登录的只报总数。
@Observable
final class AnnouncementStore {
    /// 应用内唯一的一份。
    static let shared = AnnouncementStore()

    /// 正在或等着弹出的一条。
    struct Presentation: Identifiable {
        let announcement: Announcement
        let media: AnnouncementMedia
        /// 「开发」页的预览：不记看过、不上报、不真的领。
        var isPreview = false

        var id: UUID { announcement.id }
    }

    /// 一条公告在本机的观看记录。
    nonisolated struct Record: Codable, Equatable {
        /// 弹过几次。
        var shownCount = 0
        /// 上次弹出的时刻。
        var lastShownAt = Date.distantPast
        /// 不用再弹了：普通公告弹过一次，或礼物已经领到、已经结束。
        var isFinished = false
    }

    /// 没报成功、留着下次再报的事件。
    private struct QueuedEvent: Codable {
        let id: UUID
        let event: AnnouncementEvent
        let version: String
        /// 是哪个账号做的，存账号键「服务器地区:用户 ID」（`ServerRegion.accountKey(for:)`）；没登录时为 nil。
        /// 换了账号就不再报，免得记到别人头上；只在本机比较用，不发给服务器。
        let userID: String?
    }

    /// 没领的礼物最多弹几次。
    static let giftPresentationLimit = 3

    /// 没领的礼物隔多久再提醒。
    static let giftRemindInterval: TimeInterval = 24 * 60 * 60

    /// 两次向服务器取公告至少隔多久；中间反复切换前后台时用上次取到的。
    static let fetchInterval: TimeInterval = 10 * 60

    /// 本机记录最多留多少条，旧的丢掉。
    private static let recordLimit = 200

    /// 最多留多少条没报成功的事件。
    private static let queueLimit = 50

    static let recordsKey = "announcement.records"
    static let queueKey = "announcement.eventQueue"
    static let firstVersionKey = "announcement.firstVersion"

    /// 该弹、但还在等界面空下来的一条。
    private(set) var pending: Presentation?

    /// 正在显示的一条；非 nil 时弹出弹层。
    var presented: Presentation?

    /// 这次打开已经弹过公告；退到后台后清掉，但弹层还开着就切走的不清，回来仍算弹过。
    private(set) var hasPresentedThisVisit = false

    /// 没登录时点了「登录后领取」，真的登录后可以再弹一次；没登录成不算。
    private var canPresentAgainAfterSignIn = false

    /// 是不是还没决定这次弹不弹公告；「发现新版本」和截图记账介绍要等它有结论。
    var isDeciding: Bool { activeCheckCount > 0 || pending != nil }

    /// 用户是不是正在用语音记账；由语音那边接上，没接上时当作没有。
    @ObservationIgnored var isVoiceInUse: () -> Bool = { false }

    /// 正在进行的检查数。
    private var activeCheckCount = 0

    /// 上次取到的公告；换账号、换语言、隔太久时重新取。
    private var fetched: (items: [Announcement], owner: String, language: String, at: Date)?

    /// 最近一次检查用的账号和接口，上报时用它。
    private var audience: AnnouncementAudience?

    /// 是否正在补报事件。
    private var isFlushing = false

    /// 每条公告的观看记录。
    private var records: [String: Record]

    /// 保存记录的本机存储。
    private let defaults: UserDefaults

    /// 本机安装的营销版本号。
    private let currentVersion: String

    /// 下载视频和静态图。
    private let loadMedia: (Announcement.Clip?) async -> AnnouncementMedia

    /// 创建状态。
    ///
    /// - Parameters:
    ///   - defaults: 保存记录的本机存储，测试时注入隔离实例。
    ///   - currentVersion: 本机营销版本号。
    ///   - loadMedia: 下载视频和静态图，测试可以替换。
    init(
        defaults: UserDefaults = .standard,
        currentVersion: String = AppVersion.marketingVersion,
        loadMedia: @escaping (Announcement.Clip?) async -> AnnouncementMedia = { await AnnouncementMediaLoader.load($0) }
    ) {
        self.defaults = defaults
        self.currentVersion = currentVersion
        self.loadMedia = loadMedia
        records = defaults.data(forKey: Self.recordsKey)
            .flatMap { try? JSONDecoder().decode([String: Record].self, from: $0) } ?? [:]
    }

    // MARK: - 决定弹哪一条

    /// 记下这台设备第一次用的版本，只在第一次记：引导已经完成的是老用户，记为 0，以后的新功能都能看到；
    /// 引导没完成的是新装的，记当前版本，对他们来说这个版本的功能都是新的，不用介绍。
    ///
    /// - Parameter isOnboardingCompleted: 这次启动时首次引导是否已经完成。
    func rememberFirstVersion(isOnboardingCompleted: Bool) {
        guard defaults.string(forKey: Self.firstVersionKey) == nil else { return }
        defaults.set(isOnboardingCompleted ? "0" : currentVersion, forKey: Self.firstVersionKey)
    }

    /// 这条现在能不能弹。
    ///
    /// - Parameters:
    ///   - announcement: 公告。
    ///   - userID: 当前登录账号。
    ///   - now: 现在。
    func canShow(_ announcement: Announcement, userID: String?, now: Date) -> Bool {
        if announcement.kind == .feature {
            guard let minVersion = announcement.minVersion,
                  let firstVersion = defaults.string(forKey: Self.firstVersionKey),
                  AppStoreLookup.isVersion(minVersion, newerThan: firstVersion)
            else { return false }
        }
        guard let record = records[Self.recordKey(announcement, userID: userID)] else { return true }
        return !record.isFinished && now.timeIntervalSince(record.lastShownAt) >= Self.giftRemindInterval
    }

    /// 记录的键：普通公告每台设备只看一次；礼物是送给账号的，每个账号各记各的，没登录时看过、登录后还会再弹。
    /// 领到以后没登录的那份也一起记为完成，退出登录后不再提醒。
    private static func recordKey(_ announcement: Announcement, userID: String?) -> String {
        guard announcement.gift != nil else { return announcement.id.uuidString }
        return "\(announcement.id.uuidString)|\(userID ?? "guest")"
    }

    /// 看一次有没有该弹的公告；有就先下好视频，记为待弹，由调用方挑没有别的弹层的时候弹出。
    ///
    /// 每次打开 App、登录后都会调用。网络不通时这次不弹，不提示。所在的 Task 被取消时不下结论。
    ///
    /// - Parameters:
    ///   - audience: 当前账号和接口。
    ///   - language: 界面语言，`zh-Hans`、`zh-Hant` 或 `en`。
    ///   - isDark: 是不是深色外观，决定下载哪一段视频。
    ///   - isSuppressed: 这次打开能不能弹：从小组件等进来的、弹过「需要更新」的不弹。等待期间可能变，所以传闭包。
    ///   - delay: 先等多久，让启动动画走完。
    ///   - now: 当前时间，测试可以指定。
    func check(
        audience: AnnouncementAudience,
        language: String,
        isDark: Bool,
        isSuppressed: () -> Bool,
        after delay: Duration = .zero,
        now: Date = .now
    ) async {
        self.audience = audience
        activeCheckCount += 1
        defer { activeCheckCount -= 1 }
        if delay > .zero {
            try? await Task.sleep(for: delay)
        }
        guard !Task.isCancelled, presented == nil,
              !hasPresentedThisVisit || (canPresentAgainAfterSignIn && audience.userID != nil)
        else { return }
        pending = nil
        let items = await fetchItems(audience: audience, language: language, now: now)
        guard !Task.isCancelled else { return }
        Task { await flushEvents() }
        guard !isSuppressed(),
              let next = items.first(where: { canShow($0, userID: audience.userID, now: now) })
        else { return }
        let media = await loadMedia(next.media?.clip(isDark: isDark))
        guard !Task.isCancelled, !isSuppressed(), presented == nil else { return }
        pending = Presentation(announcement: next, media: media)
    }

    /// 取公告：离上次不久就用上次的，否则向服务器取；取不到时当作没有。
    private func fetchItems(audience: AnnouncementAudience, language: String, now: Date) async -> [Announcement] {
        let owner = audience.userID ?? ""
        if let fetched, fetched.owner == owner, fetched.language == language,
           now.timeIntervalSince(fetched.at) < Self.fetchInterval {
            return fetched.items
        }
        guard let items = try? await audience.api.fetch(language: language, isSignedIn: audience.userID != nil) else {
            return []
        }
        fetched = (items, owner, language, now)
        return items
    }

    // MARK: - 弹出和之后

    /// 弹出待弹的一条。
    func presentPending() {
        guard let pending else { return }
        self.pending = nil
        presented = pending
        hasPresentedThisVisit = true
        canPresentAgainAfterSignIn = false
    }

    /// 这次不弹了：退到后台，或等的时候变成不能弹。
    func dropPending() {
        pending = nil
    }

    /// App 退到后台，这次打开结束。
    func endVisit() {
        // 弹层还开着就切走的，回来时它还在，仍算这次弹过
        hasPresentedThisVisit = presented != nil
        canPresentAgainAfterSignIn = false
        pending = nil
    }

    /// 弹层显示出来了：记为看过，并上报。
    ///
    /// - Parameters:
    ///   - presentation: 显示的那条。
    ///   - now: 当前时间，测试可以指定。
    func markShown(_ presentation: Presentation, now: Date = .now) {
        guard !presentation.isPreview else { return }
        update(presentation.announcement, userID: audience?.userID) { record in
            record.shownCount += 1
            record.lastShownAt = now
            record.isFinished = presentation.announcement.gift == nil || record.shownCount >= Self.giftPresentationLimit
        }
        report(.shown, for: presentation)
    }

    /// 上报用户点了什么；失败的留着下次打开再报。
    ///
    /// - Parameters:
    ///   - event: 做了什么。
    ///   - presentation: 哪一条。
    func report(_ event: AnnouncementEvent, for presentation: Presentation) {
        guard !presentation.isPreview, let audience else { return }
        var queue = loadQueue()
        queue.append(QueuedEvent(
            id: presentation.announcement.id,
            event: event,
            version: currentVersion,
            userID: audience.userID
        ))
        saveQueue(queue)
        Task { await flushEvents() }
    }

    /// 没登录时点了「登录后领取」：真的登录后可以接着再弹一次；没登录就回来的，这次仍算弹过。
    func allowPresentingAfterSignIn() {
        canPresentAgainAfterSignIn = true
    }

    /// 领礼物。成功或已经结束的不再弹；网络失败的可以再点，不会重复入账。
    ///
    /// - Parameter presentation: 哪一条。
    /// - Returns: 领到了什么。
    /// - Throws: `AnnouncementClaimError`。
    func claim(_ presentation: Presentation) async throws -> AnnouncementGiftResult {
        if presentation.isPreview, let gift = presentation.announcement.gift {
            // 预览按「不是会员、领了马上开始」显示
            let hasMembership = gift.membershipDays > 0
            return AnnouncementGiftResult(
                points: gift.points,
                membershipDays: gift.membershipDays,
                membershipExpiresAt: hasMembership ? Date.now.addingTimeInterval(TimeInterval(gift.membershipDays) * 86_400) : nil
            )
        }
        guard let audience, audience.userID != nil else { throw AnnouncementClaimError.retryable }
        do {
            let result = try await audience.api.claim(id: presentation.announcement.id)
            finish(presentation.announcement, userID: audience.userID)
            // 没登录的那份也记为完成，免得退出登录后又提醒已经领过的；带上时刻，免得记录太多时最先被丢掉
            update(presentation.announcement, userID: nil) { record in
                record.isFinished = true
                record.lastShownAt = .now
            }
            return result
        } catch AnnouncementClaimError.ended {
            finish(presentation.announcement, userID: audience.userID)
            throw AnnouncementClaimError.ended
        }
    }

    /// 「开发」页预览：直接弹出，不联网、不记录。
    ///
    /// - Parameter announcement: 示例公告。
    func presentPreview(_ announcement: Announcement) {
        presented = Presentation(announcement: announcement, media: .none, isPreview: true)
    }

    // MARK: - 本机记录和补报

    /// 把某个账号的记录记为不用再弹；`userID` 为 nil 时是没登录的那份。
    private func finish(_ announcement: Announcement, userID: String?) {
        update(announcement, userID: userID) { $0.isFinished = true }
    }

    /// 改某个账号的一条观看记录并保存，`userID` 为 nil 时是没登录的那份；太多时丢掉最早看的。
    private func update(_ announcement: Announcement, userID: String?, change: (inout Record) -> Void) {
        let key = Self.recordKey(announcement, userID: userID)
        var record = records[key] ?? Record()
        change(&record)
        records[key] = record
        if records.count > Self.recordLimit,
           let oldest = records.min(by: { $0.value.lastShownAt < $1.value.lastShownAt })?.key {
            records[oldest] = nil
        }
        defaults.set(try? JSONEncoder().encode(records), forKey: Self.recordsKey)
    }

    /// 按先后补报事件；遇到报不出去的就停，留着下次。别的账号做的不报，直接丢掉。
    private func flushEvents() async {
        guard !isFlushing, let audience else { return }
        isFlushing = true
        defer { isFlushing = false }
        while let next = loadQueue().first {
            if next.userID == audience.userID {
                let isDone = await audience.api.report(
                    next.event,
                    id: next.id,
                    version: next.version,
                    isSignedIn: next.userID != nil
                )
                guard isDone else { return }
            }
            // 等网络时可能又排进来新的，重新读一次再去掉最前面这条
            saveQueue(Array(loadQueue().dropFirst()))
        }
    }

    private func loadQueue() -> [QueuedEvent] {
        defaults.data(forKey: Self.queueKey).flatMap { try? JSONDecoder().decode([QueuedEvent].self, from: $0) } ?? []
    }

    private func saveQueue(_ queue: [QueuedEvent]) {
        defaults.set(try? JSONEncoder().encode(Array(queue.suffix(Self.queueLimit))), forKey: Self.queueKey)
    }
}
