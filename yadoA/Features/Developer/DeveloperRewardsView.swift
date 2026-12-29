#if DEBUG
import SwiftData
import SwiftUI

/// 「开发 › 签到和礼包」：重置签到、设连签、漏签测补签卡；记账礼包与评分弹窗；新年第一罐的封罐和赠点。
///
/// 只给连 dev 的包：服务端只有 dev 环境开放重置接口，DebugProd 连的是线上。
struct DeveloperRewardsView: View {
    @Environment(\.locale) private var locale
    @Environment(AuthStore.self) private var authStore
    @Environment(\.modelContext) private var modelContext

    /// 当前账号的 AI 点数与签到状态。
    let aiPoints: AIPointsStore

    /// 当作这个月已经记满天数，不用真的记七天就有记账礼包，见 `LedgerGiftDebug`。
    @AppStorage(LedgerGiftDebug.fullMonthKey) private var treatsLedgerMonthAsFull = false

    /// 把这个月当作新年第一罐，见 `BeanJarEditionDebug`。
    @AppStorage(BeanJarEditionDebug.storageKey) private var treatsMonthAsNewYearJar = false

    /// 最近一次封罐测试操作的结果，显示在这一组的脚注里。
    @State private var jarGiftToolResult: String?

    /// 评分弹窗记下的状态文字；评分状态存在 UserDefaults 里，每次操作后重新取。
    @State private var reviewPromptDescription = ""

    /// 最近一次记账礼包、评分测试操作的结果，显示在这一组的脚注里。
    @State private var ledgerGiftToolResult: String?

    /// 是否正在服务端重置签到；期间重置按钮不可点。
    @State private var isResettingCheckIn = false

    /// 最近一次签到测试操作的结果，显示在签到测试的脚注里。
    @State private var checkInToolResult: String?

    var body: some View {
        Form {
            checkInToolsSection(aiPoints)
            ledgerGiftToolsSection(aiPoints)
            jarGiftToolsSection(aiPoints)
        }
        .developerPage("developer.page.rewards")
    }

    /// 签到测试：重置签到引导、清空签到记录，以及按各档礼包把连签设成差一天，今天一签就拿到礼包。
    ///
    /// 连签天数取服务端下发的礼包规则（周 7 → 设 6 天），规则改了不用改这里。
    ///
    /// - Parameter aiPoints: 当前账号的 AI 点数与签到状态。
    private func checkInToolsSection(_ aiPoints: AIPointsStore) -> some View {
        let isSignedIn = authStore.userID != nil
        return Section {
            DeveloperInfoRow(titleKey: "developer.checkIn.status", value: checkInStatusDescription(aiPoints))

            Button(text("developer.checkIn.resetGuide")) {
                aiPoints.resetCheckInGuide()
                checkInToolResult = text("developer.checkIn.done.guide")
            }
            .disabled(!isSignedIn)
            .accessibilityIdentifier("developer-check-in-reset-guide")

            Button(text("developer.checkIn.clear"), role: .destructive) {
                resetCheckIn(aiPoints, AICheckInResetOptions(streak: 0))
            }
            .disabled(!isSignedIn || isResettingCheckIn)
            .accessibilityIdentifier("developer-check-in-clear")

            ForEach(aiPoints.checkInStatus?.giftTiers ?? [], id: \.self) { rule in
                Button(streakTitle(for: rule)) {
                    resetCheckIn(aiPoints, AICheckInResetOptions(streak: max(rule.everyDays - 1, 0)))
                }
                .disabled(!isSignedIn || isResettingCheckIn)
                .accessibilityIdentifier("developer-check-in-streak-\(rule.tier.rawValue)")
            }

            // 服务端开了补签卡才有：昨天漏签，今天签到时用不用卡；再加上本月的卡已用，测卡用完时照常断签
            if aiPoints.checkInStatus?.protection?.isEnabled == true {
                let streak = protectionTestStreak(aiPoints)
                Button(protectionTitle("developer.checkIn.missedYesterday", streak: streak)) {
                    resetCheckIn(aiPoints, AICheckInResetOptions(streak: streak, missedYesterday: true))
                }
                .disabled(!isSignedIn || isResettingCheckIn)
                .accessibilityIdentifier("developer-check-in-missed-yesterday")

                Button(protectionTitle("developer.checkIn.cardUsed", streak: streak)) {
                    resetCheckIn(aiPoints, AICheckInResetOptions(streak: streak, missedYesterday: true, cardUsed: true))
                }
                .disabled(!isSignedIn || isResettingCheckIn)
                .accessibilityIdentifier("developer-check-in-card-used")
            }
        } header: {
            Text(text("developer.section.checkIn"))
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if let checkInToolResult {
                    Text(checkInToolResult)
                        .foregroundStyle(.primary)
                }
                Text(text("developer.checkIn.footer"))
            }
        }
        // 礼包规则来自签到状态，进本页时拉一次，没拿到时只显示清空
        .task { await aiPoints.refreshCheckInStatus() }
    }

    /// 记账礼包与评分弹窗测试：当作记满、重新开一次、让评分能再弹一次。
    ///
    /// - Parameter aiPoints: 当前账号的 AI 点数与礼包状态。
    private func ledgerGiftToolsSection(_ aiPoints: AIPointsStore) -> some View {
        let isSignedIn = authStore.userID != nil
        return Section {
            DeveloperInfoRow(titleKey: "developer.ledgerGift.status", value: ledgerGiftDescription(aiPoints))
            DeveloperInfoRow(titleKey: "developer.reviewPrompt.status", value: reviewPromptDescription)

            Toggle(text("developer.ledgerGift.full"), isOn: $treatsLedgerMonthAsFull)
                .disabled(!isSignedIn)
                .accessibilityIdentifier("developer-ledger-gift-full")

            Button(text("developer.ledgerGift.reset"), role: .destructive) {
                resetLedgerGift(aiPoints)
            }
            .disabled(!isSignedIn || isResettingCheckIn)
            .accessibilityIdentifier("developer-ledger-gift-reset")

            Button(text("developer.reviewPrompt.reset")) {
                resetReviewPrompt(recordedDayCount: 0, resultKey: "developer.reviewPrompt.done.reset")
            }
            .accessibilityIdentifier("developer-review-prompt-reset")

            // 差一天到保底：再记一笔就弹；这时天数也够看完罐子、分享完月度图就弹
            Button(text("developer.reviewPrompt.almost")) {
                resetReviewPrompt(
                    recordedDayCount: ReviewPromptPolicy.entryDayThreshold - 1,
                    resultKey: "developer.reviewPrompt.done.almost"
                )
            }
            .accessibilityIdentifier("developer-review-prompt-almost")
        } header: {
            Text(text("developer.section.ledgerGift"))
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if let ledgerGiftToolResult {
                    Text(ledgerGiftToolResult)
                        .foregroundStyle(.primary)
                }
                Text(text("developer.ledgerGift.footer"))
            }
        }
        // 进本页、拨动开关后重新数一遍，不沿用已经数过的月份，关掉开关才会变回真实情况
        .task(id: treatsLedgerMonthAsFull) {
            reviewPromptDescription = Self.describeReviewPrompt()
            await recountLedgerGift(aiPoints)
        }
    }

    /// 封罐和赠点测试：把这个月当作新年第一罐，从头再走一遍。
    ///
    /// - Parameter aiPoints: 当前账号的 AI 点数。
    private func jarGiftToolsSection(_ aiPoints: AIPointsStore) -> some View {
        Section {
            Toggle(text("developer.jarGift.newYear"), isOn: $treatsMonthAsNewYearJar)
                .accessibilityIdentifier("developer-jar-gift-new-year")

            Button(text("developer.jarGift.reset"), role: .destructive) {
                resetJarGift(aiPoints)
            }
            .disabled(isResettingCheckIn)
            .accessibilityIdentifier("developer-jar-gift-reset")
        } header: {
            Text(text("developer.section.jarGift"))
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if let jarGiftToolResult {
                    Text(jarGiftToolResult)
                        .foregroundStyle(.primary)
                }
                Text(text("developer.jarGift.footer"))
            }
        }
    }

    /// 重新数哪几个月记满了，再查有没有能开的记账礼包。
    private func recountLedgerGift(_ aiPoints: AIPointsStore) async {
        let earned = await LedgerGift.earnedMonths(known: [], context: modelContext)
        guard !Task.isCancelled else { return }
        await aiPoints.refreshLedgerGift(earnedMonths: earned)
    }

    /// 清掉记账礼包的打开记录，首页重新提示；服务端把它和签到一起清空。
    private func resetLedgerGift(_ aiPoints: AIPointsStore) {
        isResettingCheckIn = true
        ledgerGiftToolResult = nil
        Task {
            let result = await aiPoints.resetCheckInForTesting(AICheckInResetOptions(streak: 0))
            isResettingCheckIn = false
            switch result {
            case .success:
                LedgerGiftHomeHint.resetForTesting()
                await recountLedgerGift(aiPoints)
                ledgerGiftToolResult = text("developer.ledgerGift.done.reset")
            case let .failure(error):
                ledgerGiftToolResult = AccountLocalization.formatted(
                    "developer.checkIn.failed",
                    value: String(describing: error),
                    locale: locale
                )
            }
        }
    }

    /// 封罐动画重新播；登录了的话，服务端的赠点也能再领一次（和签到一起清空）。
    private func resetJarGift(_ aiPoints: AIPointsStore) {
        BeanJarEditionDebug.reset()
        guard authStore.userID != nil else {
            jarGiftToolResult = text("developer.jarGift.done.reset")
            return
        }
        isResettingCheckIn = true
        jarGiftToolResult = nil
        Task {
            let result = await aiPoints.resetCheckInForTesting(AICheckInResetOptions(streak: 0))
            isResettingCheckIn = false
            switch result {
            case .success:
                jarGiftToolResult = text("developer.jarGift.done.reset")
            case let .failure(error):
                jarGiftToolResult = AccountLocalization.formatted(
                    "developer.checkIn.failed",
                    value: String(describing: error),
                    locale: locale
                )
            }
        }
    }

    /// 让评分弹窗能再弹一次。
    ///
    /// - Parameters:
    ///   - recordedDayCount: 记过账的天数设成几天。
    ///   - resultKey: 完成后在脚注里显示的文案。
    private func resetReviewPrompt(recordedDayCount: Int, resultKey: String) {
        ReviewPromptStore.shared.resetForTesting(recordedDayCount: recordedDayCount)
        reviewPromptDescription = Self.describeReviewPrompt()
        ledgerGiftToolResult = text(resultKey)
    }

    /// 记账礼包状态的原始描述：哪几个月记满了、现在能开哪个月的。
    private func ledgerGiftDescription(_ aiPoints: AIPointsStore) -> String {
        let earned = aiPoints.ledgerGiftEarnedMonths.joined(separator: ", ")
        return "earned: \(earned.isEmpty ? "—" : earned), open: \(aiPoints.ledgerGift?.checkInDate ?? "—")"
    }

    /// 评分弹窗状态的原始描述：记过几天账、什么时候弹过。
    private static func describeReviewPrompt() -> String {
        let policy = ReviewPromptStore.shared.policy
        return "days: \(policy.recordedDayCount), prompted: \(policy.promptedAt?.formatted() ?? "—")"
    }

    /// 签到状态的原始描述：今天是否已签、连签天数、待开礼包数；服务端开了补签卡时再加剩余张数和今天能保住的日子。
    ///
    /// - Parameter aiPoints: 当前账号的 AI 点数与签到状态。
    private func checkInStatusDescription(_ aiPoints: AIPointsStore) -> String {
        guard let status = aiPoints.checkInStatus else { return "—" }
        var description = "checkedIn: \(status.checkedIn), streak: \(status.streak), gifts: \(aiPoints.unopenedGifts.count)"
        if let protection = status.protection {
            description += ", cards: \(protection.cardsLeft)/\(protection.cardsPerMonth), pending: \(protection.pendingDate ?? "—")"
        }
        return description
    }

    /// 测补签卡时补出的连签天数：差一天拿周礼包，用卡签到就能顺带看到礼包；没拿到周礼包规则时按 6 天。
    ///
    /// - Parameter aiPoints: 当前账号的 AI 点数与签到状态。
    private func protectionTestStreak(_ aiPoints: AIPointsStore) -> Int {
        max((aiPoints.checkInStatus?.rule(for: .weekly)?.everyDays ?? 7) - 1, 1)
    }

    /// 补签卡测试按钮的文案，例如“连签 6 天、昨天漏签（今天可用补签卡）”。
    ///
    /// - Parameters:
    ///   - key: 文案的本地化键。
    ///   - streak: 补出的连签天数。
    private func protectionTitle(_ key: String, streak: Int) -> String {
        AccountLocalization.formatted(key, value: streak.formatted(.number.locale(locale)), locale: locale)
    }

    /// 把连签设成差一天拿到这档礼包的按钮文案，例如“连签设为 6 天（今天签到得周礼包）”。
    ///
    /// - Parameter rule: 这档礼包的规则。
    private func streakTitle(for rule: AICheckInGiftRule) -> String {
        String(
            format: text("developer.checkIn.streak"),
            locale: locale,
            max(rule.everyDays - 1, 0).formatted(.number.locale(locale)),
            text(rule.tier.titleKey)
        )
    }

    /// 在服务端重置签到，完成后在脚注里显示结果。
    ///
    /// - Parameters:
    ///   - aiPoints: 当前账号的 AI 点数与签到状态。
    ///   - options: 补几天连签（0 为清空）、昨天是否漏签、本月的补签卡是否已用。
    private func resetCheckIn(_ aiPoints: AIPointsStore, _ options: AICheckInResetOptions) {
        isResettingCheckIn = true
        checkInToolResult = nil
        Task {
            let result = await aiPoints.resetCheckInForTesting(options)
            isResettingCheckIn = false
            switch result {
            case .success:
                checkInToolResult = text("developer.checkIn.done.reset")
            case let .failure(error):
                checkInToolResult = AccountLocalization.formatted(
                    "developer.checkIn.failed",
                    value: String(describing: error),
                    locale: locale
                )
            }
        }
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
#endif
