import Foundation
import SwiftData

/// 把习惯写成给用户看的文字；分类、账户现查，改了名也跟着变。
struct BookkeepingHabitText {
    /// 分类目录，取分类名称。
    let catalog: BookkeepingCategoryCatalog

    /// 还能记的账户的名称，按账户 ID 取；停用、删除、币种和账本对不上的不在里面。
    let accountNames: [UUID: String]

    /// 能记进截图的账户，看付款方式的习惯有没有被后来新建的账户盖过。
    private let candidates: [ScreenshotAccountCandidate]

    /// 文案语言。
    let locale: Locale

    /// - Parameters:
    ///   - catalog: 分类目录。
    ///   - accounts: 本机的全部账户。
    ///   - ledgerCurrencyCode: 当前账本币种。
    ///   - locale: 文案语言。
    init(catalog: BookkeepingCategoryCatalog, accounts: [Account], ledgerCurrencyCode: String, locale: Locale) {
        self.catalog = catalog
        self.locale = locale
        let usable = Set(
            accounts
                .filter { !$0.isUnlinked && $0.acceptsBookkeepingEntries(ledgerCurrencyCode: ledgerCurrencyCode) }
                .map(\.id)
        )
        accountNames = Account.displayNames(for: accounts, locale: locale).filter { usable.contains($0.key) }
        candidates = ScreenshotLocalBookkeeper.candidates(
            from: accounts, currencyCode: ledgerCurrencyCode, locale: locale
        )
    }

    /// 列表里名字下面的一行：「餐饮 · 招行卡」；收入的前面写「收入」，不照着用的写明为什么。
    func summary(of habit: BookkeepingHabit) -> String {
        if let replaced = replacedNote(of: habit) { return replaced }
        var parts: [String] = []
        if case let .merchant(isIncome) = habit.subject {
            if isIncome { parts.append(text("bookkeeping.entry.type.income")) }
            if habit.isCategoryVarying {
                parts.append(text("habit.varying"))
            } else if let key = habit.categoryKey {
                parts.append(categoryTitle(key, isIncome: isIncome) ?? text("habit.category.missing"))
            } else if !habit.categoryPicks.isEmpty {
                // 转给个人的只选过一次，还没到照着记的次数
                parts.append(text("habit.category.pending"))
            }
        }
        if let accountID = habit.accountID {
            parts.append(accountName(accountID))
        }
        // 账户只选过一次，还没到照着记的次数
        if parts.isEmpty || (parts.count == 1 && habit.subject == .merchant(isIncome: true)) {
            parts.append(text("habit.account.pending"))
        }
        return parts.joined(separator: " · ")
    }

    /// 付款方式的习惯定下以后又新建了它的账户：「已经有「微信」账户了，这条不用了」；照常用的为 nil。
    private func replacedNote(of habit: BookkeepingHabit) -> String? {
        habit.newerAccount(in: candidates).map {
            AccountLocalization.formatted("habit.account.replaced", value: $0.name, locale: locale)
        }
    }

    /// 详情里名字下面的说明：哪天、怎么记住的；不照着用的、分类不固定的说清为什么。
    func origin(of habit: BookkeepingHabit) -> String {
        if let replaced = replacedNote(of: habit) { return replaced }
        if habit.isCategoryVarying, case let .merchant(isIncome) = habit.subject {
            var titles: [String] = []
            for pick in habit.categoryPicks {
                if let title = categoryTitle(pick.value, isIncome: isIncome), !titles.contains(title) { titles.append(title) }
            }
            let names = titles.formatted(.list(type: .and, width: .narrow).locale(locale))
            return AccountLocalization.formatted("habit.origin.varying", value: names, locale: locale)
        }
        let day = habit.updatedAt.formatted(.dateTime.month().day().locale(locale))
        return AccountLocalization.formatted("habit.origin.\(habit.source.rawValue)", value: day, locale: locale)
    }

    /// 习惯里的账户名称；不能记了的写「账户不在了」一类的说明，用户选过不关联的写「不关联账户」。
    func accountName(_ id: UUID) -> String {
        if id == Account.unlinkedID { return text("account.unlinked.name") }
        return accountNames[id] ?? text("habit.account.missing")
    }

    /// 分类名称；已删除时为 nil。
    func categoryTitle(_ key: String, isIncome: Bool) -> String? {
        guard let item = catalog.item(direction: isIncome ? .income : .expense, key: key), !item.isDeleted else { return nil }
        return item.title(locale: locale)
    }

    /// 取一条文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

extension BookkeepingHabitLesson {
    /// 学到以后的轻提示：「记住了，瑞幸以后记到餐饮」；只作废了旧的、还没记住新的：「以后微信不再记到现金」。
    ///
    /// - Parameters:
    ///   - context: 读分类、账户名称的上下文。
    ///   - locale: 文案语言。
    @MainActor
    func message(in context: ModelContext, locale: Locale) -> String {
        func message(_ name: String, _ target: String) -> String {
            let key = isDropped ? "habit.toast.dropped" : "habit.toast.learned"
            return String(format: AccountLocalization.string(key, locale: locale), locale: locale, name, target)
        }
        switch self {
        case let .category(name, isIncome, categoryKey), let .categoryDropped(name, isIncome, categoryKey):
            let item = VoiceToolExecutor.catalog(in: context)
                .resolvedItem(direction: isIncome ? .income : .expense, key: categoryKey)
            return message(name, item.title(locale: locale))
        case let .varying(name):
            return AccountLocalization.formatted("habit.toast.varying", value: name, locale: locale)
        case let .account(name, accountID), let .accountDropped(name, accountID):
            guard accountID != Account.unlinkedID else {
                return message(name, AccountLocalization.string("account.unlinked.name", locale: locale))
            }
            let accounts = (try? context.fetch(FetchDescriptor<Account>())) ?? []
            return message(name, Account.displayNames(for: accounts, locale: locale)[accountID] ?? "")
        }
    }
}
