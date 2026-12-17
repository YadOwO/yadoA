import Foundation
import SwiftData
import Testing
@testable import yadoA

/// 启动页找疑似订阅：异步扫描在后台识别、连续保存合并成一次，以及结果写回。
@Suite("启动页找疑似订阅", .serialized)
@MainActor
struct UserSubscriptionLedgerScanTests {
    /// 记下扫描调用，验证合并和有没有重复扫描。
    @MainActor
    private final class ScanRecorder {
        /// 每次扫描收到的条件和今天。
        var calls: [(existingNames: [String], today: Int)] = []

        /// 记下一次扫描。
        func record(existingNames: [String], today: Int) {
            calls.append((existingNames, today))
        }
    }

    /// 在账本里记四笔按月、同金额、仍在扣的「Netflix」支出。
    private func seedNetflix(in container: ModelContainer) throws {
        let context = ModelContext(container)
        let account = Account(
            id: UUID(),
            typeRawValue: AccountType.cash.rawValue,
            templateID: nil,
            name: "现金",
            note: nil,
            lastFourDigits: nil,
            balance: 1000,
            currencyCode: "CNY",
            createdAt: .now,
            updatedAt: .now
        )
        context.insert(account)
        try context.save()
        let repository = LocalExpenseRepository(container: container)
        for day in [20260915, 20261015, 20261115, 20261215] {
            try repository.save(DiningExpenseDraft(accountID: account.id, amountText: "68", transactionDay: day, note: "Netflix"))
        }
    }

    /// 写一条随便什么数据，让本地数据保存一次（`dataVersion` 加一）。
    private func saveSomething(in container: ModelContainer) throws {
        let context = ModelContext(container)
        context.insert(
            Account(
                id: UUID(),
                typeRawValue: AccountType.cash.rawValue,
                templateID: nil,
                name: "新账户",
                note: nil,
                lastFourDigits: nil,
                balance: 0,
                currencyCode: "CNY",
                createdAt: .now,
                updatedAt: .now
            )
        )
        try context.save()
    }

    @Test("异步扫描在后台识别，结果和同步扫描一样")
    func asyncScanMatchesSyncScan() async throws {
        let container = try AccountDataContainer.inMemory().modelContainer
        try seedNetflix(in: container)
        let sync = UserSubscriptionLedgerScan.candidates(
            context: ModelContext(container),
            ledgerCurrencyCode: "CNY",
            subscriptions: [],
            rules: [],
            dismissedKeys: [],
            today: 20261218
        )
        let asyncFound = await UserSubscriptionLedgerScan.candidates(
            container: container,
            ledgerCurrencyCode: "CNY",
            existingNames: [],
            dismissedKeys: [],
            today: 20261218
        )
        let found = try #require(asyncFound)
        #expect(found == sync)
        #expect(found.first?.key == "netflix")
    }

    @Test("连续保存合并成一次：新的刷新取消还没算的旧刷新，只按最新条件扫描一次；同条件不重复扫描")
    func coalescesConsecutiveRefreshes() async throws {
        let suiteName = "UserSubscriptionLedgerScanTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let container = try AccountDataContainer.inMemory().modelContainer
        let recorder = ScanRecorder()
        let expected = UserSubscriptionLedgerCandidate(
            key: "netflix",
            name: "Netflix",
            amount: 68,
            foreign: nil,
            previousAmount: nil,
            priceChangedDay: nil,
            frequency: .monthly,
            occurrenceCount: 4,
            lastChargeDay: 20261215,
            nextChargeDay: 20270115,
            accountID: UUID(),
            categoryKey: nil,
            firstChargeDay: 20260915
        )
        let store = UserSubscriptionLedgerFindingsStore(
            defaults: defaults,
            settleDelay: .milliseconds(200),
            scan: { _, _, existingNames, _, today in
                recorder.record(existingNames: existingNames, today: today)
                return [expected]
            }
        )

        let first = Task {
            await store.refresh(container: container, ledgerCurrencyCode: "CNY", existingNames: ["旧"], today: 20261215)
        }
        // 第一次还在等的时候保存一次，再用新条件刷新：应该取消第一次，只按第二次的条件算
        try await Task.sleep(for: .milliseconds(20))
        let before = store.dataVersion
        try saveSomething(in: container)
        for _ in 0..<200 where store.dataVersion == before {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(store.dataVersion > before)
        let second = Task {
            await store.refresh(container: container, ledgerCurrencyCode: "CNY", existingNames: ["新"], today: 20261216)
        }
        await first.value
        await second.value

        let expectedNames: [String] = ["新"]
        let expectedCandidates: [UserSubscriptionLedgerCandidate] = [expected]
        #expect(recorder.calls.count == 1)
        #expect(recorder.calls.first?.existingNames == expectedNames)
        #expect(recorder.calls.first?.today == 20261216)
        #expect(store.candidates == expectedCandidates)

        // 条件没变时再刷新不再扫描
        await store.refresh(container: container, ledgerCurrencyCode: "CNY", existingNames: ["新"], today: 20261216)
        #expect(recorder.calls.count == 1)
    }
}
