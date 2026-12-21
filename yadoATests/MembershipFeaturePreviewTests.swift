import Foundation
import Testing
@testable import yadoA

/// 验证会员功能演示：示例金额按账本币种换算取整、外币示例避开账本币种、订阅页示例每天都排得出来、每个功能的文案都有三种语言、开发页手动指定会员状态。
@Suite("会员功能演示")
@MainActor
struct MembershipFeaturePreviewTests {
    @Test("账本是人民币或没有汇率时，示例金额原样不动")
    func keepsAmountWithoutConversion() {
        #expect(MembershipFeatureSamples.amount(25, currencyCode: "CNY", rate: 0.14) == 25)
        #expect(MembershipFeatureSamples.amount(25, currencyCode: "USD", rate: nil) == 25)
    }

    @Test("换成账本币种后取整：一千以上取到十位，一百以上取到个位，其余按币种小数位")
    func roundsConvertedAmounts() {
        // 86,420 × 0.14 = 12,098.8 → 12,100
        #expect(MembershipFeatureSamples.amount(86_420, currencyCode: "USD", rate: 0.14) == 12_100)
        // 1,820 × 0.14 = 254.8 → 255
        #expect(MembershipFeatureSamples.amount(1_820, currencyCode: "USD", rate: 0.14) == 255)
        // 25 × 0.14 = 3.5
        #expect(MembershipFeatureSamples.amount(25, currencyCode: "USD", rate: 0.14) == Decimal(string: "3.5"))
        // 日元不带小数：58 × 20.8 = 1,206.4 → 1,210；15 × 20.8 = 312 → 312；2 × 20.8 = 41.6 → 42
        #expect(MembershipFeatureSamples.amount(58, currencyCode: "JPY", rate: Decimal(string: "20.8")) == 1_210)
        #expect(MembershipFeatureSamples.amount(15, currencyCode: "JPY", rate: Decimal(string: "20.8")) == 312)
        #expect(MembershipFeatureSamples.amount(2, currencyCode: "JPY", rate: Decimal(string: "20.8")) == 42)
    }

    @Test("外币示例三笔，都不是账本币种，主货币金额按汇率折算")
    func foreignSpendsAvoidLedgerCurrency() {
        let locale = Locale(identifier: "en")
        for ledger in ["CNY", "USD", "EUR", "JPY"] {
            let spends = MembershipFeatureSamples.foreignSpends(ledgerCurrencyCode: ledger, locale: locale)
            #expect(spends.count == 3)
            #expect(spends.allSatisfy { $0.currencyCode != ledger })
            #expect(Set(spends.map(\.row.id)).count == 3)
        }
    }

    @Test("订阅页演示：不管今天几号，本月月历上四个示例订阅各有一笔，比免费版上限多，“手指”点的是本月有扣费、不是今天的两天")
    func subscriptionPageSampleWorksEveryDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let locale = Locale(identifier: "zh-Hans")
        let start = try #require(calendar.date(from: DateComponents(year: 2027, month: 11, day: 1, hour: 10)))
        // 2027-11-01 起五个月的每一天：30 天、31 天的月份，跨年和闰年二月都走一遍
        for offset in 0 ..< 152 {
            let now = try #require(calendar.date(byAdding: .day, value: offset, to: start))
            let sample = MembershipFeatureSamples.subscriptionPage(now: now, locale: locale, calendar: calendar, currencyCode: "CNY")
            #expect(sample.month.days.contains { $0.transactionDay == sample.today }, "\(sample.today)")
            #expect(sample.month.occurrences.count == 4, "\(sample.today)")
            #expect(Set(sample.month.occurrences.map(\.subscriptionID)).count == 4, "\(sample.today)")
            #expect(sample.month.occurrences.count > MembershipLimits.freeSubscriptions, "\(sample.today)")
            #expect(sample.tappedDays.count == 2, "\(sample.today)")
            #expect(sample.tappedDays.allSatisfy { !$0.occurrences.isEmpty && !$0.isToday }, "\(sample.today)")
        }
    }

    @Test("导出为 Excel 的演示：四笔明细、三个账户，金额两位小数，文件名和真正导出时一样")
    func excelSheetSample() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let locale = Locale(identifier: "en_US")
        let now = try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 2, hour: 10)))
        let sample = MembershipFeatureSamples.excelSheet(now: now, locale: locale, calendar: calendar, currencyCode: "CNY")

        #expect(sample.entries.count == 4)
        #expect(sample.accounts.count == 3)
        // 往前数五天，跨年也照样写成 yyyy-MM-dd
        #expect(sample.entries.first?.date == "2026-12-28")
        #expect(sample.entries.last?.date == "2027-01-02")
        #expect(sample.entries.first?.amount == "38.00")
        #expect(sample.accounts.first?.balance == "58,300.00")
        #expect(sample.fileName == ExcelExportService.fileName(exportedAt: now, locale: locale, calendar: calendar))
    }

    @Test("每个功能的标题、说明和要点都有英文、简体、繁体")
    func everyFeatureIsLocalized() throws {
        // 和 LocalizationCompletenessTests 一样直接读源码里的文案目录
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: "yadoA")
            .appending(path: "Localizable.xcstrings")
        let catalog = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        let strings = try #require(catalog?["strings"] as? [String: Any])
        for feature in MembershipFeature.allCases {
            for key in [feature.titleKey, feature.detailKey] + feature.pointKeys {
                let entry = strings[key] as? [String: Any]
                let localizations = entry?["localizations"] as? [String: Any]
                // 先取出语言集合再断言：直接写在 #expect 里，宏展开会对非可选的 Set 用可选链，编译不过
                let languages = Set(localizations?.keys.map { $0 } ?? [])
                #expect(languages.isSuperset(of: ["en", "zh-Hans", "zh-Hant"]), "\(key)")
            }
        }
    }

    @Test("开发页手动指定会员状态：当作会员、当作非会员都盖过账号真实状态，存下来重启后还在")
    func debugOverrideWins() throws {
        let suite = "membership.preview.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = makeStore(defaults: defaults)
        #expect(store.isMember == false)

        store.setDebugOverride(.member)
        #expect(store.isMember)
        #expect(store.state == .notMember)

        let restarted = makeStore(defaults: defaults)
        #expect(restarted.debugOverride == .member)
        #expect(restarted.isMember)

        restarted.setDebugOverride(.notMember)
        #expect(restarted.isMember == false)

        restarted.setDebugOverride(nil)
        #expect(makeStore(defaults: defaults).debugOverride == nil)
    }

    /// 一个没登录、不联网的会员状态。
    private func makeStore(defaults: UserDefaults) -> MembershipStore {
        MembershipStore(
            api: FakeMembershipAPI(page: AIMembershipPage(isEnabled: false, appAccountToken: nil, plans: [], monthlyPoints: 300, membership: nil)),
            storeKit: FakeMembershipStoreKit(),
            deliver: { _ in .deferred(nil) },
            currentUserID: { nil },
            isNetworkAllowed: { false },
            defaults: defaults
        )
    }
}
