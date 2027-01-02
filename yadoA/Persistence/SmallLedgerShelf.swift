import Foundation
import Observation

/// 首页现在翻开的是哪一本，以及「默认记到这本」开在哪一本上；没有翻开小账本时是日常。
///
/// 都记在本机、不同步：重新打开 App 停在上次翻开的那本，直到用户自己翻走。每台设备各翻各的、各设各的。
/// 「看着哪本就记到哪本」：记账页的「＋」、话筒、从那里进的聊天页，小组件和控制中心按钮都读 `recordingTarget`；
/// 截图记账和另外三页的话筒读 `elsewhereTarget`，平时进日常，「默认记到这本」开着的那几天进那一本。
/// 自动扣的、批量导的一直进日常。
@MainActor
@Observable
final class SmallLedgerShelf {
    /// 翻开的一本；名字存一份，话筒这类不查库的地方直接用。
    struct OpenLedger: Codable, Equatable, Identifiable, Sendable {
        /// 小账本的 UUID。
        let id: UUID

        /// 小账本的名字。
        let name: String
    }

    /// 「默认记到这本」：哪一本、从哪天到哪天。同时只有一本。
    struct DefaultPeriod: Codable, Equatable, Sendable {
        /// 记到哪本。
        let ledger: OpenLedger

        /// 开始那天，`YYYYMMDD`；可以是以后的日子。
        let startDay: Int

        /// 结束那天，`YYYYMMDD`，这天也算；过了自己停。
        let endDay: Int
    }

    /// 翻开着小账本、却记进了日常的那种入口。
    enum MissedSource: String, Codable, Sendable {
        /// 截图记账。
        case screenshot

        /// 在图表、账户、我的这三页说的。
        case voice
    }

    /// 刚刚记进日常、多半想记到翻开的那本的一笔；那本的页面上据此露出一张小纸条。
    struct MissedEntry: Codable, Equatable, Sendable {
        /// 当时翻开的那本。
        let ledgerID: UUID

        /// 从哪里记的。
        let source: MissedSource

        /// 哪天记的，`YYYYMMDD`；过了这天纸条自己收起。
        let day: Int
    }

    /// 应用内唯一的一份。
    static let shared = SmallLedgerShelf()

    /// 翻开的那本存在 UserDefaults 里的键。
    static let storageKey = "smallLedger.open"

    /// 「默认记到这本」存在 UserDefaults 里的键。
    static let defaultPeriodKey = "smallLedger.default"

    /// 刚记进日常的那一笔存在 UserDefaults 里的键。
    static let missedEntryKey = "smallLedger.missed"

    /// 已经提醒过、或已经会用「默认记到这本」的那几本存在 UserDefaults 里的键。
    static let remindedKey = "smallLedger.reminded"

    /// 现在翻开的小账本；`nil` 是日常。
    private(set) var openLedger: OpenLedger?

    /// 「默认记到这本」；没开时为 `nil`。日子还没到、刚过完还没收起时也在，能不能用看 `activeDefault`。
    private(set) var defaultPeriod: DefaultPeriod?

    /// 刚记进日常的那一笔，见 `missedEntry(for:)`。
    private var missed: MissedEntry?

    /// 在记账页上动手记一笔该记到哪本：翻开着小账本时是那本，提示里写明；没翻开时是日常，
    /// 平时提示和没用多账本时一样，别的入口正默认记到小账本时写明是日常。
    var recordingTarget: VoiceLedgerTarget {
        openLedger.map { VoiceLedgerTarget(id: $0.id, name: $0.name, isMentioned: true) }
            ?? VoiceLedgerTarget(isMentioned: activeDefault != nil)
    }

    /// 不在记账页上记的（截图记账，图表、账户、我的三页的话筒）该记到哪本：平时是日常，
    /// 「默认记到这本」开着的那几天是那一本。在那三页问「花了多少」仍按每月收支算。
    var elsewhereTarget: VoiceLedgerTarget {
        activeDefault.map { VoiceLedgerTarget(id: $0.id, name: $0.name, isMentioned: true, answersForMonth: true) }
            ?? .daily
    }

    /// 今天正默认记到哪本；没开、还没到开始那天、已经过了结束那天时为 `nil`。
    var activeDefault: OpenLedger? {
        guard let defaultPeriod else { return nil }
        let today = today()
        return defaultPeriod.startDay <= today && today <= defaultPeriod.endDay ? defaultPeriod.ledger : nil
    }

    /// 一本现在设的那一段，还没到开始那天的也算；没设、已经过完时为 `nil`。
    ///
    /// - Parameters:
    ///   - ledgerID: 哪一本。
    ///   - today: 今天，`YYYYMMDD`。
    func defaultPeriod(for ledgerID: UUID, today: Int) -> DefaultPeriod? {
        defaultPeriod.flatMap { $0.ledger.id == ledgerID && $0.endDay >= today ? $0 : nil }
    }

    /// 请首页打开「多账本」那一层：公告点了「去看看」时设为 `true`，首页取走后清掉。
    var isPresentationRequested = false

    /// 读写用的存储。
    @ObservationIgnored private let defaults: UserDefaults

    /// 今天是哪天，`YYYYMMDD`。
    @ObservationIgnored private let today: () -> Int

    /// 创建一份，读出上次翻开的那本和「默认记到这本」。
    ///
    /// - Parameters:
    ///   - defaults: 读写用的存储；测试传入隔离的实例。
    ///   - today: 今天是哪天；测试传入固定的日子。
    init(
        defaults: UserDefaults = .standard,
        today: @escaping () -> Int = { TransactionDay.encode(.now, calendar: .current) }
    ) {
        self.defaults = defaults
        self.today = today
        openLedger = Self.read(OpenLedger.self, forKey: Self.storageKey, from: defaults)
        defaultPeriod = Self.read(DefaultPeriod.self, forKey: Self.defaultPeriodKey, from: defaults)
        missed = Self.read(MissedEntry.self, forKey: Self.missedEntryKey, from: defaults)
    }

    /// 翻开一本；`nil` 是翻回日常。
    ///
    /// - Parameter ledger: 要翻开的小账本。
    func open(_ ledger: OpenLedger?) {
        guard openLedger != ledger else { return }
        openLedger = ledger
        write(ledger, forKey: Self.storageKey)
    }

    // MARK: - 默认记到这本

    /// 打开、改日期或关掉「默认记到这本」；开在一本上时，原来开着的那本自然就停了。
    ///
    /// - Parameter period: 哪一本、从哪天到哪天；`nil` 是关掉。
    func setDefault(_ period: DefaultPeriod?) {
        guard defaultPeriod != period else { return }
        defaultPeriod = period
        write(period, forKey: Self.defaultPeriodKey)
        // 已经会用了，以后不用再提醒
        if let period { finishReminding(about: period.ledger.id) }
    }

    /// 照账本里现在的样子对一遍：那本改了名就跟着改，已经不在了就关掉。
    ///
    /// - Parameter ledgers: 现在有的全部小账本。
    func refreshDefault(from ledgers: [OpenLedger]) {
        guard let period = defaultPeriod else { return }
        guard let ledger = ledgers.first(where: { $0.id == period.ledger.id }) else {
            setDefault(nil)
            return
        }
        setDefault(DefaultPeriod(ledger: ledger, startDay: period.startDay, endDay: period.endDay))
    }

    /// 过了结束那天就收起来，把那本交给调用方提示一句；没过、没开时返回 `nil`。
    func takeEndedDefault() -> OpenLedger? {
        guard let period = defaultPeriod, today() > period.endDay else { return nil }
        setDefault(nil)
        return period.ledger
    }

    // MARK: - 记进了日常的提醒

    /// 记下一笔：翻开着小账本，却从别处记进了日常。每一本只提醒一次。
    ///
    /// - Parameter source: 从哪里记的。
    func noteEntryInDaily(_ source: MissedSource) {
        // 日子设在以后的那本，用户已经知道有这个设置
        guard let openLedger, defaultPeriod?.ledger.id != openLedger.id,
              !remindedLedgerIDs.contains(openLedger.id.uuidString)
        else { return }
        let entry = MissedEntry(ledgerID: openLedger.id, source: source, day: today())
        guard missed != entry else { return }
        missed = entry
        write(entry, forKey: Self.missedEntryKey)
    }

    /// 今天有没有该在这本的页面上提醒的一笔。
    ///
    /// - Parameter ledgerID: 正在看的那本。
    func missedEntry(for ledgerID: UUID) -> MissedEntry? {
        guard let missed, missed.ledgerID == ledgerID, missed.day == today() else { return nil }
        return missed
    }

    /// 这一本不再提醒：点了纸条、收起了纸条，或已经打开过「默认记到这本」。
    ///
    /// - Parameter ledgerID: 哪一本。
    func finishReminding(about ledgerID: UUID) {
        if !remindedLedgerIDs.contains(ledgerID.uuidString) {
            defaults.set(remindedLedgerIDs + [ledgerID.uuidString], forKey: Self.remindedKey)
        }
        guard missed?.ledgerID == ledgerID else { return }
        missed = nil
        write(MissedEntry?.none, forKey: Self.missedEntryKey)
    }

    /// 已经提醒过的那几本。
    private var remindedLedgerIDs: [String] { defaults.stringArray(forKey: Self.remindedKey) ?? [] }

    // MARK: - 存取

    /// 清空本机数据时一起清掉：翻开的那本、「默认记到这本」和提醒记录，里面有用户起的账本名。
    func erase() {
        open(nil)
        setDefault(nil)
        missed = nil
        for key in [Self.missedEntryKey, Self.remindedKey] { defaults.removeObject(forKey: key) }
    }

    /// 读出一项；没存过、读不懂时为 `nil`。
    private static func read<Value: Decodable>(_ type: Value.Type, forKey key: String, from defaults: UserDefaults) -> Value? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    /// 存下一项；`nil` 时删掉。
    private func write(_ value: (some Encodable)?, forKey key: String) {
        guard let value, let data = try? JSONEncoder().encode(value) else {
            defaults.removeObject(forKey: key)
            return
        }
        defaults.set(data, forKey: key)
    }
}

/// 一句话、一张截图要记到哪本：发出这句话、开始处理这张截图时定下来，处理期间翻到别的本子也不变。
nonisolated struct VoiceLedgerTarget: Equatable, Sendable {
    /// 小账本的 UUID；`nil` 是日常。
    var id: UUID?

    /// 小账本的名字；`nil` 是日常。
    var name: String?

    /// 结果提示里要不要写明记到了哪本：用着小账本时才写，没用多账本的人看到的和以前一样。
    var isMentioned = false

    /// 问「花了多少」时仍按每月收支算，不只算这一本：在图表、账户、我的这三页说的，只是默认记到这本，眼前看的不是它。
    var answersForMonth = false

    /// 日常，提示里不写。
    static let daily = VoiceLedgerTarget()

    /// 问「花了多少」时算哪本。
    var summaryScope: VoiceLedgerTarget { answersForMonth ? .daily : self }
}
