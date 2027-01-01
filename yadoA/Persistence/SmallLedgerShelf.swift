import Foundation
import Observation

/// 首页现在翻开的是哪一本；没有翻开小账本时是日常。
///
/// 记在本机、不同步：重新打开 App 停在上次翻开的那本，直到用户自己翻走。每台设备各翻各的。
/// 「看着哪本就记到哪本」：记账页的「＋」、话筒、从那里进的聊天页，小组件和控制中心按钮都读它；
/// 截屏记账、另外三页的话筒、自动扣的、批量导的都进日常。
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

    /// 应用内唯一的一份。
    static let shared = SmallLedgerShelf()

    /// 存在 UserDefaults 里的键。
    static let storageKey = "smallLedger.open"

    /// 现在翻开的小账本；`nil` 是日常。
    private(set) var openLedger: OpenLedger?

    /// 在记账页上动手记一笔该记到哪本：翻开着小账本时是那本，提示里写明；没翻开时是日常，提示和没用多账本时一样。
    var recordingTarget: VoiceLedgerTarget {
        openLedger.map { VoiceLedgerTarget(id: $0.id, name: $0.name, isMentioned: true) } ?? .daily
    }

    /// 请首页打开「多账本」那一层：公告点了「去看看」时设为 `true`，首页取走后清掉。
    var isPresentationRequested = false

    /// 读写用的存储。
    @ObservationIgnored private let defaults: UserDefaults

    /// 创建一份，读出上次翻开的那本。
    ///
    /// - Parameter defaults: 读写用的存储；测试传入隔离的实例。
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        openLedger = defaults.data(forKey: Self.storageKey).flatMap {
            try? JSONDecoder().decode(OpenLedger.self, from: $0)
        }
    }

    /// 翻开一本；`nil` 是翻回日常。
    ///
    /// - Parameter ledger: 要翻开的小账本。
    func open(_ ledger: OpenLedger?) {
        guard openLedger != ledger else { return }
        openLedger = ledger
        guard let ledger, let data = try? JSONEncoder().encode(ledger) else {
            defaults.removeObject(forKey: Self.storageKey)
            return
        }
        defaults.set(data, forKey: Self.storageKey)
    }
}

/// 一句话、一张截图要记到哪本：发出这句话、开始处理这张截图时定下来，处理期间翻到别的本子也不变。
nonisolated struct VoiceLedgerTarget: Equatable, Sendable {
    /// 小账本的 UUID；`nil` 是日常。
    var id: UUID?

    /// 小账本的名字；`nil` 是日常。
    var name: String?

    /// 结果提示里要不要写明记到了哪本：翻开着小账本时才写，没用多账本的人看到的和以前一样。
    var isMentioned = false

    /// 日常，提示里不写。
    static let daily = VoiceLedgerTarget()
}
