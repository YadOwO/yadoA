import Foundation
import SwiftData
import Testing
@testable import yadoA

/// 「记住的习惯」：只学用户亲手定的，同一个商家只留一条，来回换过的不硬记；发给 AI 的只有还能用的。
@Suite("记住的习惯")
@MainActor
struct BookkeepingHabitTests {
    private let store: BookkeepingHabitStore
    private let defaults: UserDefaults

    /// 每次学都往后推一分钟，先后不会一样。
    private let start = Date(timeIntervalSince1970: 1_797_000_000)

    private let wallet = UUID()
    private let card = UUID()

    init() throws {
        defaults = try #require(UserDefaults(suiteName: "habits-\(UUID().uuidString)"))
        store = BookkeepingHabitStore(defaults: defaults)
    }

    // MARK: - 名字

    @Test("商家名：去掉括号里的分店，不分大小写和空格；没有文字、好几行、太长的不学")
    func merchantNames() {
        #expect(BookkeepingHabitName.merchant("瑞幸（万达店）")?.name == "瑞幸")
        #expect(BookkeepingHabitName.merchant(" Luckin Coffee ")?.key == BookkeepingHabitName.merchant("luckin  coffee")?.key)
        #expect(BookkeepingHabitName.merchant("美团")?.key != BookkeepingHabitName.merchant("美团打车")?.key)
        #expect(BookkeepingHabitName.merchant("（临时）")?.name == "（临时）")
        #expect(BookkeepingHabitName.merchant(nil) == nil)
        #expect(BookkeepingHabitName.merchant("2026") == nil)
        #expect(BookkeepingHabitName.merchant("午饭\n很好吃") == nil)
        #expect(BookkeepingHabitName.merchant("中午和同事一起在公司楼下新开的那家店吃牛肉面") == nil)
    }

    @Test("付款方式：空格、全角括号不影响对上，尾号不一样的是另一种")
    func paymentMethodNames() {
        let key = BookkeepingHabitName.paymentMethod("招商银行(9999)")?.key
        #expect(key != nil)
        #expect(BookkeepingHabitName.paymentMethod(" 招商 银行（9999）")?.key == key)
        #expect(BookkeepingHabitName.paymentMethod("招商银行(1234)")?.key != key)
        #expect(BookkeepingHabitName.paymentMethod("  ") == nil)
    }

    // MARK: - 学分类

    @Test("改一次分类就照改过的记，再改以新的为准；支出和收入互不影响")
    func newestCategoryWins() {
        #expect(pickCategory("瑞幸", "dining", minute: 0) == .category(name: "瑞幸", isIncome: false, categoryKey: "dining"))
        #expect(category("瑞幸（国贸店）") == "dining")
        #expect(category("瑞幸", isIncome: true) == nil)

        #expect(pickCategory("瑞幸", "shopping", minute: 1) == .category(name: "瑞幸", isIncome: false, categoryKey: "shopping"))
        #expect(category("瑞幸") == "shopping")
        #expect(store.habits.count == 1)

        // 又选了一样的：没有新东西，不用再告诉用户
        #expect(pickCategory("瑞幸", "shopping", minute: 2) == nil)
    }

    @Test("同一笔改来改去只算最后一次，不会算成不固定")
    func repeatedEditsOnOneEntryCountOnce() {
        let transactionID = UUID()
        for (minute, key) in ["dining", "shopping", "dining", "pets"].enumerated() {
            pickCategory("盒马", key, transactionID: transactionID, minute: minute)
        }
        #expect(category("盒马") == "pets")
        #expect(store.habits.first?.categoryPicks.count == 1)
    }

    @Test("来回换过分类的算不固定，不再照着记；连着选几次同一个又固定下来")
    func varyingMerchant() {
        pickCategory("淘宝", "pets", minute: 0)
        pickCategory("淘宝", "clothing", minute: 1)
        #expect(category("淘宝") == "clothing")
        #expect(pickCategory("淘宝", "pets", minute: 2) == .varying(name: "淘宝"))
        #expect(category("淘宝") == nil)
        #expect(store.habit(forMerchant: "淘宝", isIncome: false)?.isCategoryVarying == true)
        // 已经是不固定的，不重复提示
        #expect(pickCategory("淘宝", "clothing", minute: 3) == nil)

        pickCategory("淘宝", "clothing", minute: 4)
        pickCategory("淘宝", "clothing", minute: 5)
        #expect(category("淘宝") == "clothing")
    }

    // MARK: - 学账户

    @Test("商家的账户连着两次选同一个才算；「不关联账户」不算")
    func merchantAccountNeedsTwoPicks() {
        #expect(pickAccount("加油", card, minute: 0) == nil)
        #expect(account("加油") == nil)
        #expect(pickAccount("加油", card, minute: 1) == .account(name: "加油", accountID: card))
        #expect(account("加油") == card)
        pickAccount("加油", Account.unlinkedID, minute: 2)
        #expect(account("加油") == card)
        // 偶尔换一次：先不照旧的记，也不照新的记
        pickAccount("加油", wallet, minute: 3)
        #expect(account("加油") == nil)
    }

    @Test("截图记的一笔写了付款方式：改它的账户，记住的是付款方式，一次就算，不记成商家的习惯")
    func editingScreenshotEntryLearnsPaymentMethod() {
        let old = entry("瑞幸", "dining", account: wallet)
        store.trackPaymentMethod("招商银行(9999)", transactionID: old.transactionID)
        var new = old
        new.accountID = card
        #expect(store.learnEdit(from: old, to: new, at: start) == .account(name: "招商银行(9999)", accountID: card))
        #expect(store.accountID(forPaymentMethod: "招商银行（9999）", in: []) == card)
        #expect(store.accountID(forPaymentMethod: "招商银行(1234)", in: []) == nil)
        #expect(store.habit(forMerchant: "瑞幸", isIncome: false) == nil)
    }

    // MARK: - 后来新建了账户

    @Test("付款方式的习惯定下以后才新建了明确就是它的账户：听账户的；账户先有、或建好以后又选过的，听习惯的")
    func newerAccountOutranksPaymentHabit() {
        let cash = candidate("现金", minute: -9)
        let cases: [(method: String, name: String, templateID: String, tail: String?)] = [
            ("微信", "微信", "virtualAccount.wechat", nil),
            ("零钱", "WeChat", "virtualAccount.wechat", nil),
            ("支付宝", "支付宝", "virtualAccount.alipay", nil),
            ("花呗", "花呗", "creditCard.huabei", nil),
            ("招商银行信用卡(4412)", "招商银行信用卡", "creditCard.cmb", "4412")
        ]
        for item in cases {
            for choice in [cash.id, Account.unlinkedID] {
                func remembered(accountMinute: Int) -> UUID? {
                    let account = candidate(item.name, item.templateID, tail: item.tail, minute: accountMinute)
                    return store.accountID(forPaymentMethod: item.method, in: [cash, account])
                }
                pickPayment(item.method, choice, minute: 0)
                #expect(store.accountID(forPaymentMethod: item.method, in: [cash]) == choice)
                #expect(remembered(accountMinute: -1) == choice)
                #expect(remembered(accountMinute: 1) == nil)
                // 建好账户以后又选了一次：习惯是后定的
                pickPayment(item.method, choice, minute: 2)
                #expect(remembered(accountMinute: 1) == choice)
            }
        }
        // 不删用户的习惯，只是不照着用
        #expect(store.habits.count == cases.count)
    }

    @Test("后来新建的账户只是像、对得上好几个，或习惯本来就指向它：仍听习惯；商家的习惯不受影响")
    func keepsPaymentHabitWhenNewerAccountIsNotCertain() throws {
        let cash = candidate("现金", minute: -9)
        let wechat = candidate("微信", "virtualAccount.wechat", minute: 1)
        let secondWeChat = candidate("微信零钱通", "virtualAccount.wechat", minute: 1)
        let credit = candidate("招商银行信用卡", "creditCard.cmb", minute: 1)
        let otherCredit = candidate("招商银行信用卡", "creditCard.cmb", tail: "8888", minute: 1)
        let debit = candidate("招商银行储蓄卡", "debitCard.cmb", minute: 1)
        for method in ["微信", "招商银行(9999)", "招商银行信用卡(4412)"] { pickPayment(method, cash.id, minute: 0) }

        #expect(store.accountID(forPaymentMethod: "微信", in: [cash, wechat, secondWeChat]) == cash.id)
        #expect(store.accountID(forPaymentMethod: "招商银行(9999)", in: [cash, credit, debit]) == cash.id)
        #expect(store.accountID(forPaymentMethod: "招商银行信用卡(4412)", in: [cash, otherCredit]) == cash.id)

        pickPayment("微信", wechat.id, minute: 0)
        #expect(store.accountID(forPaymentMethod: "微信", in: [cash, wechat]) == wechat.id)

        for minute in 3...4 { pickAccount("支付宝", cash.id, minute: minute) }
        let merchant = try #require(store.habit(forMerchant: "支付宝", isIncome: false))
        #expect(!merchant.isOutdated(in: [cash, candidate("支付宝", "virtualAccount.alipay", minute: 9)]))
    }

    // MARK: - 只学用户定的

    @Test("改账时只学动过的那项：只改金额、备注什么都不学")
    func editLearnsOnlyChangedFields() {
        let old = entry("午饭", "dining", account: wallet)
        var renamed = old
        renamed.note = "晚饭"
        #expect(store.learnEdit(from: old, to: renamed, at: start) == nil)
        #expect(store.habits.isEmpty)

        var moved = old
        moved.categoryKey = "shopping"
        #expect(store.learnEdit(from: old, to: moved, at: start) != nil)
        #expect(store.habits.first?.accountPicks.isEmpty == true)
    }

    @Test("只切换收支方向、没点分类：预填的默认分类不学；点过才学")
    func editIgnoresPrefilledCategoryAfterDirectionSwitch() {
        let old = entry("星巴克", "dining", account: wallet)
        var flipped = old
        flipped.isIncome = true
        flipped.categoryKey = "salary"
        #expect(store.learnEdit(from: old, to: flipped, isCategoryPicked: false, at: start) == nil)
        #expect(store.habits.isEmpty)

        #expect(store.learnEdit(from: old, to: flipped, isCategoryPicked: true, at: start) != nil)
    }

    @Test("撤销以后不算；去掉了勾的留着")
    func forgetsUndonePicks() {
        let transactionID = UUID()
        pickCategory("瑞幸", "dining", transactionID: transactionID, minute: 0)
        store.forget(transactionID: transactionID)
        #expect(store.habits.isEmpty)

        pickCategory("全家", "dining", transactionID: transactionID, minute: 1)
        store.habits.first.map { store.setHabitEnabled(false, id: $0.id) }
        store.forget(transactionID: transactionID)
        #expect(store.habits.count == 1)
    }

    // MARK: - 用户要哪些不要哪些

    @Test("去掉勾：不照着记，也不再学；删掉的以后还能重新学")
    func disabledHabitIsNeitherUsedNorLearned() throws {
        pickCategory("全家", "dining", minute: 0)
        let id = try #require(store.habits.first?.id)
        store.setHabitEnabled(false, id: id)
        #expect(category("全家") == nil)
        #expect(pickCategory("全家", "shopping", minute: 1) == nil)
        #expect(store.habits.first?.categoryKey == "dining")
        #expect(store.activeHabits.isEmpty)

        store.delete(id: id)
        #expect(pickCategory("全家", "shopping", minute: 2) != nil)
        #expect(category("全家") == "shopping")
    }

    @Test("总开关关着：不用也不学，已经记住的留着；存下来，重新打开 App 还在")
    func masterSwitch() {
        pickCategory("瑞幸", "dining", minute: 0)
        store.setEnabled(false)
        #expect(category("瑞幸") == nil)
        #expect(pickCategory("全家", "dining", minute: 1) == nil)
        #expect(store.habits.count == 1)

        let reopened = BookkeepingHabitStore(defaults: defaults)
        #expect(!reopened.isEnabled)
        #expect(reopened.habits == store.habits)
        reopened.setEnabled(true)
        #expect(reopened.habit(forMerchant: "瑞幸", isIncome: false)?.categoryKey == "dining")

        reopened.erase()
        #expect(BookkeepingHabitStore(defaults: defaults).habits.isEmpty)
    }

    @Test("在习惯页定下的直接固定：不固定的又固定，账户不用等第二次；分类和账户都去掉就整条没了")
    func editedOnPage() throws {
        for (minute, key) in ["pets", "clothing", "pets"].enumerated() { pickCategory("淘宝", key, minute: minute) }
        var habit = try #require(store.habits.first)
        habit.setCategory("shopping")
        habit.setAccount(card)
        store.replace(habit)
        #expect(category("淘宝") == "shopping")
        #expect(account("淘宝") == card)

        habit.setCategory(nil)
        habit.setAccount(nil)
        store.replace(habit)
        #expect(store.habits.isEmpty)
    }

    @Test("超过上限去掉最久没动过的，用户去掉了勾的不去")
    func dropsOldestOverLimit() throws {
        pickCategory("最早不要的", "dining", minute: 0)
        let unwanted = try #require(store.habits.first?.id)
        store.setHabitEnabled(false, id: unwanted)
        for index in 1...BookkeepingHabitStore.limit { pickCategory("商家\(index)号", "dining", minute: index) }
        #expect(store.habits.count == BookkeepingHabitStore.limit)
        #expect(store.habits.contains { $0.id == unwanted })
        #expect(category("商家1号") == nil)
        #expect(category("商家2号") == "dining")
    }

    #if DEBUG
    @Test("「开发」页的示例：每种样子都有，重复填不会多；清掉以后只剩用户自己定过的")
    func samplesComeAndGo() {
        pickCategory("瑞幸", "shopping", minute: 0)
        let now = start.addingTimeInterval(86_400)

        BookkeepingHabitSamples.fill(store, accountIDs: [wallet, card], now: now)
        BookkeepingHabitSamples.fill(store, accountIDs: [wallet, card], now: now)
        #expect(store.habits.count == 7)
        #expect(store.habits.filter { !$0.isEnabled }.map(\.name) == ["京东"])
        #expect(store.habits.filter(\.isCategoryVarying).map(\.name) == ["美团"])
        #expect(category("工资", isIncome: true) == "salary")
        #expect(account("滴滴") == wallet)
        #expect(store.accountID(forPaymentMethod: "招商银行(9999)", in: []) == card)

        BookkeepingHabitSamples.clear(store)
        #expect(store.habits.map(\.name) == ["瑞幸"])
        #expect(category("瑞幸") == "shopping")
    }
    #endif

    // MARK: - 发给 AI

    @Test("发给 AI：不固定、「其他」、已删除的分类不带，默认账户不带；付款方式另外一份，默认账户也带")
    func sendsUsableHabits() throws {
        let ledger = try Ledger()
        let wechat = try ledger.addAccount("微信")
        let credit = try ledger.addAccount("信用卡")
        let closed = try ledger.addAccount("旧卡", isActive: false)
        pickCategory("瑞幸", "dining", minute: 0)
        pickCategory("老李", BookkeepingCategoryKey.other, minute: 1)
        pickCategory("猫粮", "custom.gone", minute: 2)
        for (minute, key) in ["pets", "clothing", "pets"].enumerated() { pickCategory("淘宝", key, minute: 3 + minute) }
        for minute in 6...7 { pickAccount("加油", credit, minute: minute) }
        for minute in 8...9 { pickAccount("早饭", wechat, minute: minute) }
        for minute in 10...11 { pickAccount("停车", closed, minute: minute) }
        store.learnPaymentMethod("招商银行(9999)", accountID: wechat, transactionID: UUID(), source: .asked, at: start)
        store.learnPaymentMethod("旧卡", accountID: closed, transactionID: UUID(), source: .asked, at: start)

        let context = ledger.voiceContext(habits: store.activeHabits, defaultAccount: wechat)
        let notes: [VoiceNoteHabit] = [
            VoiceNoteHabit(note: "加油", type: .expense, accountId: credit.uuidString),
            VoiceNoteHabit(note: "瑞幸", type: .expense, categoryId: "dining")
        ]
        #expect(context.noteHabits == notes)
        let payments: [VoicePaymentHabit] = [VoicePaymentHabit(method: "招商银行(9999)", accountId: wechat.uuidString)]
        #expect(context.paymentHabits == payments)
    }

    @Test("发给 AI：付款方式的习惯定下以后才新建了它的账户的不带，账户先有的照带")
    func omitsOutdatedPaymentHabits() throws {
        let ledger = try Ledger()
        let cash = try ledger.addAccount("现金")
        _ = try ledger.addAccount("花呗", templateID: "creditCard.huabei")
        for method in ["微信", "花呗"] { pickPayment(method, cash, minute: 1) }
        pickPayment("支付宝", Account.unlinkedID, minute: 1)
        let later = start.addingTimeInterval(120)
        _ = try ledger.addAccount("微信", templateID: "virtualAccount.wechat", createdAt: later)
        _ = try ledger.addAccount("支付宝", templateID: "virtualAccount.alipay", createdAt: later)

        let context = ledger.voiceContext(habits: store.activeHabits, defaultAccount: cash)
        let payments: [VoicePaymentHabit] = [VoicePaymentHabit(method: "花呗", accountId: cash.uuidString)]
        #expect(context.paymentHabits == payments)
    }

    @Test("装不下时先带流水里常见的，再带刚定下来的")
    func prefersFrequentMerchantsOverLimit() throws {
        let ledger = try Ledger()
        let wechat = try ledger.addAccount("微信")
        let total = VoiceSessionLimits.maxNoteHabits + 20
        for index in 0..<total { pickCategory("商家\(index)号", "dining", minute: index) }
        // 最早定下来的一个，最近常去
        try ledger.addExpense("商家0号", account: wechat)

        let habits = ledger.voiceContext(habits: store.activeHabits, defaultAccount: wechat).noteHabits
        #expect(habits.count == VoiceSessionLimits.maxNoteHabits)
        #expect(habits.first?.note == "商家0号")
        #expect(habits.contains { $0.note == "商家\(total - 1)号" })
        #expect(!habits.contains { $0.note == "商家1号" })
    }

    // MARK: - 夹具

    private func entry(
        _ note: String,
        _ categoryKey: String,
        isIncome: Bool = false,
        account: UUID,
        transactionID: UUID = UUID()
    ) -> BookkeepingHabitEntry {
        BookkeepingHabitEntry(
            transactionID: transactionID, note: note, isIncome: isIncome, categoryKey: categoryKey, accountID: account
        )
    }

    /// 用户给一笔选了分类，每次默认是不同的一笔。
    @discardableResult
    private func pickCategory(
        _ note: String,
        _ categoryKey: String,
        transactionID: UUID = UUID(),
        minute: Int
    ) -> BookkeepingHabitLesson? {
        store.learnCategory(
            of: entry(note, categoryKey, account: wallet, transactionID: transactionID),
            source: .edited,
            at: start.addingTimeInterval(Double(minute) * 60)
        )
    }

    /// 用户给一笔选了账户。
    @discardableResult
    private func pickAccount(_ note: String, _ account: UUID, minute: Int) -> BookkeepingHabitLesson? {
        store.learnAccount(
            of: entry(note, "dining", account: account), source: .edited, at: start.addingTimeInterval(Double(minute) * 60)
        )
    }

    /// 用户在弹窗里给一种付款方式选了账户，每次是不同的一笔。
    private func pickPayment(_ method: String, _ account: UUID, minute: Int) {
        store.learnPaymentMethod(
            method, accountID: account, transactionID: UUID(), source: .asked,
            at: start.addingTimeInterval(Double(minute) * 60)
        )
    }

    /// 能记进去的一个账户，`minute` 是建它的时刻。
    private func candidate(
        _ name: String,
        _ templateID: String? = nil,
        tail: String? = nil,
        minute: Int
    ) -> ScreenshotAccountCandidate {
        ScreenshotAccountCandidate(
            id: UUID(), name: name, templateID: templateID, lastFourDigits: tail,
            createdAt: start.addingTimeInterval(Double(minute) * 60)
        )
    }

    /// 照着记的分类。
    private func category(_ note: String, isIncome: Bool = false) -> String? {
        store.habit(forMerchant: note, isIncome: isIncome)?.categoryKey
    }

    /// 照着记的账户。
    private func account(_ note: String) -> UUID? {
        store.habit(forMerchant: note, isIncome: false)?.accountID
    }

    /// 只在内存里的账本。
    @MainActor
    private struct Ledger {
        let data: AccountDataContainer

        init() throws {
            data = try AccountDataContainer.inMemory()
        }

        func addAccount(
            _ name: String,
            templateID: String = "virtualAccount.other",
            isActive: Bool = true,
            createdAt now: Date = Date(timeIntervalSince1970: 1_797_000_000)
        ) throws -> UUID {
            let account = Account(
                id: UUID(), typeRawValue: AccountType.virtualAccount.rawValue, templateID: templateID, name: name,
                note: nil, lastFourDigits: nil, balance: 1000, currencyCode: "CNY", createdAt: now, updatedAt: now,
                deactivatedAt: isActive ? nil : now
            )
            let context = ModelContext(data.modelContainer)
            context.insert(account)
            try context.save()
            return account.id
        }

        func addExpense(_ note: String, account: UUID) throws {
            try LocalExpenseRepository(container: data.modelContainer).save(DiningExpenseDraft(
                accountID: account, amountText: "10", transactionDay: 20261224, note: note
            ))
        }

        func voiceContext(habits: [BookkeepingHabit], defaultAccount: UUID) -> VoiceSessionContext {
            let context = ModelContext(data.modelContainer)
            context.insert(BookkeepingPreference(defaultAccountID: defaultAccount))
            try? context.save()
            return VoiceSessionContext.make(
                container: data.modelContainer, locale: Locale(identifier: "zh-Hans"), habits: habits
            )
        }
    }
}
