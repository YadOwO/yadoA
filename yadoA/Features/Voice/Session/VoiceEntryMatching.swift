import Foundation

/// 语音查询里的关键词匹配：原文包含就算；关键词是两个字以上的汉字时，读音一样也算。
///
/// 语音转写常把商家听成同音字（「瑞幸」转成「瑞星」），模型照着转写去查就找不到。
/// 读音按不带声调的拼音逐字比较，要求连续几个字的拼音完全相同，
/// 不按拼音字母串包含比较：否则「西安」（xi an）会命中「香蕉」（xiang jiao）。
nonisolated struct VoiceKeywordMatcher: Sendable {
    /// 去掉首尾空白后的关键词。
    let text: String

    /// 关键词每个字的拼音；不是两个字以上的纯汉字时为 `nil`，只按原文匹配。
    private let syllables: [String]?

    /// 关键词为空时返回 `nil`。
    init?(_ keyword: String?) {
        guard let trimmed = keyword?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        text = trimmed
        // 一个字的读音太容易撞（「书」「叔」「输」），只在两个字以上时按读音比
        let isHanOnly = trimmed.unicodeScalars.allSatisfy(\.properties.isIdeographic)
        syllables = isHanOnly && trimmed.count >= 2 ? Self.syllables(of: trimmed) : nil
    }

    /// 候选文字是否命中关键词：原文包含（不分大小写），或含有读音相同的连续几个字。
    func matches(_ candidate: String) -> Bool {
        if candidate.localizedCaseInsensitiveContains(text) { return true }
        guard let syllables,
              candidate.unicodeScalars.contains(where: \.properties.isIdeographic)
        else { return false }
        let candidateSyllables = Self.syllables(of: candidate)
        guard candidateSyllables.count >= syllables.count else { return false }
        for start in 0...(candidateSyllables.count - syllables.count)
        where Array(candidateSyllables[start..<(start + syllables.count)]) == syllables {
            return true
        }
        return false
    }

    /// 文字的拼音，按字拆开、去掉声调、转小写。
    ///
    /// 连续的字母算一段（一个字的拼音，或原样保留的英文单词）；连续的数字单独算一段，
    /// 这样数字两边的字不会被当成相邻；空白、标点（含全角的「，」「。」）、符号、emoji 等
    /// 其他字符只起分隔作用，不保留。转拼音时这些字符会粘在相邻音节上（「瑞星，」→ `xing，`），
    /// 不拆开就对不上读音。
    static func syllables(of text: String) -> [String] {
        let latin = text.applyingTransform(.mandarinToLatin, reverse: false) ?? text
        let plain = latin.applyingTransform(.stripDiacritics, reverse: false) ?? latin
        var tokens: [String] = []
        var current = ""
        // 当前这一段是否是数字段；字母段和数字段相接时也要断开
        var currentIsNumber = false
        for character in plain.lowercased() {
            let isLetter = character.isLetter
            let isNumber = !isLetter && character.isNumber
            if isLetter || isNumber {
                if !current.isEmpty && currentIsNumber != isNumber {
                    tokens.append(current)
                    current = ""
                }
                current.append(character)
                currentIsNumber = isNumber
            } else if !current.isEmpty {
                tokens.append(current)
                current = ""
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }
}

/// 解析好的流水查询条件：严格查询时看是否全部满足；查不到时给每笔流水打「有多接近」的分。
///
/// 模型给的条件常常多填了一个（猜的日期、多加的分类），或者关键词是转写出错的同音字，
/// 严格取交集时一条也查不到；这时按满足了几条找出最接近的几笔，让用户从中挑。
struct VoiceEntryConditions {
    /// 起始记账日 `YYYYMMDD`（含）；`nil` 表示不限。
    let lowerDay: Int?

    /// 结束记账日 `YYYYMMDD`（含）；`nil` 表示不限。
    let upperDay: Int?

    /// 记账日放宽后的起点：日期往往记差一两天，查最接近的时差几天的也算一半。
    let nearLowerDay: Int?

    /// 记账日放宽后的终点。
    let nearUpperDay: Int?

    /// 收支类型；最接近的结果也必须相同，收支方向很少说错。
    let entryType: BookkeepingEntryType?

    /// 分类 key。
    let categoryKeys: Set<String>?

    /// 账户。
    let accountIDs: Set<UUID>?

    /// 金额下限（含）。
    let amountMin: Decimal?

    /// 金额上限（含）。
    let amountMax: Decimal?

    /// 关键词，匹配备注或分类名称。
    let keyword: VoiceKeywordMatcher?

    /// 查最接近的流水时，记账日前后放宽的天数。
    static let nearDayTolerance = 3

    /// 最接近的流水最多返回几笔。
    static let closestLimit = 5

    /// 解析模型给的查询条件。
    ///
    /// - Parameters:
    ///   - filter: 模型给的条件。
    ///   - fractionDigits: 账本币种允许的金额小数位数。
    ///   - calendar: 放宽记账日时用的日历。
    /// - Returns: 解析好的条件；日期或金额格式不合法时为 `nil`。
    init?(_ filter: VoiceTransactionFilter, fractionDigits: Int, calendar: Calendar) {
        // 外层 Optional 表示是否给了条件，内层为 nil 表示条件格式不合法
        let dayFrom = filter.dateFrom.map { VoiceToolExecutor.transactionDay(from: $0) }
        let dayTo = filter.dateTo.map { VoiceToolExecutor.transactionDay(from: $0) }
        let minimum = filter.amountMin.map { VoiceToolExecutor.nonNegativeAmount(from: $0, fractionDigits: fractionDigits) }
        let maximum = filter.amountMax.map { VoiceToolExecutor.nonNegativeAmount(from: $0, fractionDigits: fractionDigits) }
        if dayFrom == .some(nil) || dayTo == .some(nil) || minimum == .some(nil) || maximum == .some(nil) {
            return nil
        }
        lowerDay = dayFrom.flatMap { $0 }
        upperDay = dayTo.flatMap { $0 }
        nearLowerDay = lowerDay.map { Self.shift($0, by: -Self.nearDayTolerance, calendar: calendar) ?? $0 }
        nearUpperDay = upperDay.map { Self.shift($0, by: Self.nearDayTolerance, calendar: calendar) ?? $0 }
        entryType = filter.type.map { BookkeepingEntryType($0) }
        categoryKeys = filter.categoryIds.map(Set.init)
        accountIDs = filter.accountIds.map { Set($0.compactMap(UUID.init(uuidString:))) }
        amountMin = minimum.flatMap { $0 }
        amountMax = maximum.flatMap { $0 }
        keyword = VoiceKeywordMatcher(filter.keyword)
    }

    /// 是否满足全部条件。
    ///
    /// - Parameters:
    ///   - entry: 一笔收支流水。
    ///   - categoryTitle: 这笔流水的分类在当前语言下的名称，关键词也匹配它；只在给了关键词时才取。
    func matches(_ entry: BookkeepingEntrySnapshot, categoryTitle: @autoclosure () -> String) -> Bool {
        isDayInRange(entry.transactionDay)
            && (entryType == nil || entry.entryType == entryType)
            && (categoryKeys?.contains(entry.categoryKey) ?? true)
            && (accountIDs?.contains(entry.accountID) ?? true)
            && isAmountInRange(entry.amount)
            && (keyword.map { matchesKeyword(entry, categoryTitle: categoryTitle, keyword: $0) } ?? true)
    }

    /// 一笔流水和条件有多接近，分越高越接近；收支类型不同、或给了的有区分度的条件一个都没满足时为 `nil`。
    ///
    /// 金额和关键词最能认出是哪一笔，各算 2 分；分类、账户各 1 分；日期在范围内 1 分，差几天以内 0.5 分。
    /// 只有日期对上不算：给了金额、关键词、分类或账户时，至少要对上一个，免得把同一天的别的流水都列出来。
    func closeness(of entry: BookkeepingEntrySnapshot, categoryTitle: @autoclosure () -> String) -> Double? {
        if let entryType, entry.entryType != entryType { return nil }
        var score = 0.0
        var hasDistinctiveCondition = false
        var hitsDistinctiveCondition = false
        func add(_ points: Double, given: Bool, hit: Bool) {
            guard given else { return }
            hasDistinctiveCondition = true
            if hit {
                hitsDistinctiveCondition = true
                score += points
            }
        }
        add(2, given: amountMin != nil || amountMax != nil, hit: isAmountInRange(entry.amount))
        if let keyword {
            add(2, given: true, hit: matchesKeyword(entry, categoryTitle: categoryTitle, keyword: keyword))
        }
        add(1, given: categoryKeys != nil, hit: categoryKeys?.contains(entry.categoryKey) == true)
        add(1, given: accountIDs != nil, hit: accountIDs?.contains(entry.accountID) == true)
        if hasDistinctiveCondition && !hitsDistinctiveCondition { return nil }

        if lowerDay != nil || upperDay != nil {
            if isDayInRange(entry.transactionDay) {
                score += 1
            } else if isDayNearRange(entry.transactionDay) {
                score += 0.5
            }
        }
        return score > 0 ? score : nil
    }

    private func isDayInRange(_ day: Int) -> Bool {
        (lowerDay.map { day >= $0 } ?? true) && (upperDay.map { day <= $0 } ?? true)
    }

    private func isDayNearRange(_ day: Int) -> Bool {
        (nearLowerDay.map { day >= $0 } ?? true) && (nearUpperDay.map { day <= $0 } ?? true)
    }

    private func isAmountInRange(_ amount: Decimal) -> Bool {
        (amountMin.map { amount >= $0 } ?? true) && (amountMax.map { amount <= $0 } ?? true)
    }

    /// 与页面搜索一致：关键词命中备注或分类名称都算，没写备注的流水也能按分类名找到。
    private func matchesKeyword(
        _ entry: BookkeepingEntrySnapshot,
        categoryTitle: () -> String,
        keyword: VoiceKeywordMatcher
    ) -> Bool {
        (entry.note.map(keyword.matches) ?? false) || keyword.matches(categoryTitle())
    }

    /// 把 `YYYYMMDD` 记账日挪几天；日期算不出时为 `nil`，调用方按不放宽处理。
    private static func shift(_ day: Int, by days: Int, calendar: Calendar) -> Int? {
        let gregorian = TransactionDay.gregorianCalendar(basedOn: calendar)
        guard let date = TransactionDay.date(from: day, calendar: gregorian),
              let shifted = gregorian.date(byAdding: .day, value: days, to: date)
        else { return nil }
        return TransactionDay.encode(shifted, calendar: gregorian)
    }
}
