import Foundation

/// 在本地生成一轮的结果提示，例如「已记 2 笔：午饭 ¥28.00、打车 ¥35.00」。
enum VoiceSessionSummary {
    /// 生成结果提示：先按执行顺序逐句说明周期记账和订阅的改动，再按新增、修改、删除分段说明收支流水，
    /// 最后逐句说明账户相关的改动。
    ///
    /// 周期记账和订阅放在最前面：当场记入的流水紧跟在后面，读起来是「已新建周期记账：房租…；已记 1 笔：房租…」。
    ///
    /// - Parameters:
    ///   - changes: 本轮的改动，按执行顺序排列。
    ///   - locale: 文案使用的语言环境。
    ///   - includesCategory: 每笔流水后面是否带上分类，例如「星巴克 ¥25.00（餐饮）」；没写备注、已经用分类称呼的不重复写。
    ///   - includesAccount: 每笔流水后面是否带上账户；两样都带时是「星巴克 ¥25.00（餐饮 · 微信）」。截图记账的通知用，聊天页都不带。
    /// - Returns: 本地化提示；没有改动时为「这句话我没能处理」一类的兜底文案。
    static func text(
        for changes: [VoiceChange],
        locale: Locale,
        includesCategory: Bool = false,
        includesAccount: Bool = false
    ) -> String {
        let entries = changes.compactMap(\.entryChange)
        func item(_ change: VoiceEntryChange) -> Item {
            var item = Item(change)
            // 首页行的副行就是分类名称，没写备注时为 nil：这时主行、这里的称呼已经是分类
            if includesCategory { item.categoryName = change.row?.subtitle }
            if includesAccount { item.accountName = change.accountName }
            return item
        }
        let recurringSentences = changes.compactMap { change -> String? in
            switch change {
            case let .recurring(recurringChange): recurringChange.summary
            case let .subscription(subscriptionChange): subscriptionChange.summary
            case .entry, .account: nil
            }
        }
        let accountSentences = changes.compactMap { change -> String? in
            guard case let .account(accountChange) = change else { return nil }
            return accountChange.summary
        }
        guard !recurringSentences.isEmpty || !accountSentences.isEmpty else {
            return text(forItems: entries.map(item), locale: locale)
        }
        let entryText = entries.isEmpty ? [] : [text(forItems: entries.map(item), locale: locale)]
        return (recurringSentences + entryText + accountSentences)
            .joined(separator: AccountLocalization.string("voice.summary.separator", locale: locale))
    }

    /// 结果提示里的一笔变更：只需要类型、称呼和金额，首次引导的演示也用它生成同样的提示。
    struct Item: Equatable {
        /// 变更类型。
        let kind: VoiceEntryChange.Kind

        /// 称呼这笔流水的文字，例如「午饭」。
        let label: String

        /// 不带正负号的本地化金额。
        let formattedAmount: String

        /// 跟在金额后面的分类名称，例如「餐饮」；为 nil 时不带。
        var categoryName: String? = nil

        /// 跟在金额后面的账户名称，例如「微信」；为 nil 时不带。
        var accountName: String? = nil
    }

    /// 按变更摘要生成结果提示。
    ///
    /// - Parameters:
    ///   - changes: 本轮的变更摘要，按执行顺序排列。
    ///   - locale: 文案使用的语言环境。
    /// - Returns: 本地化提示；没有变更时为兜底文案。
    static func text(forItems changes: [Item], locale: Locale) -> String {
        let listFormatter = ListFormatter()
        listFormatter.locale = locale
        func items(_ kind: VoiceEntryChange.Kind) -> [String] {
            changes.filter { $0.kind == kind }.map { change in
                let item = "\(change.label) \(change.formattedAmount)"
                let details = [change.categoryName, change.accountName].compactMap { $0 }.filter { !$0.isEmpty }
                guard !details.isEmpty else { return item }
                return String(
                    format: AccountLocalization.string("voice.summary.item_account", locale: locale),
                    locale: locale,
                    item,
                    details.joined(separator: " · ")
                )
            }
        }
        func list(_ items: [String]) -> String {
            listFormatter.string(from: items) ?? items.joined(separator: ", ")
        }
        var parts: [String] = []
        let created = items(.created)
        if !created.isEmpty {
            parts.append(String(
                format: AccountLocalization.string("voice.summary.created", locale: locale),
                locale: locale,
                created.count,
                list(created)
            ))
        }
        let updated = items(.updated)
        if !updated.isEmpty {
            parts.append(AccountLocalization.formatted("voice.summary.updated", value: list(updated), locale: locale))
        }
        let deleted = items(.deleted)
        if !deleted.isEmpty {
            parts.append(AccountLocalization.formatted("voice.summary.deleted", value: list(deleted), locale: locale))
        }
        guard !parts.isEmpty else { return AccountLocalization.string("voice.summary.none", locale: locale) }
        return parts.joined(separator: AccountLocalization.string("voice.summary.separator", locale: locale))
    }
}

extension VoiceSessionSummary.Item {
    /// 由一笔收支流水的改动生成摘要。
    fileprivate init(_ change: VoiceEntryChange) {
        self.init(kind: change.kind, label: change.label, formattedAmount: change.formattedAmount)
    }
}
