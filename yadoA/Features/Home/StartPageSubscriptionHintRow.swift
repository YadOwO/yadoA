import SwiftData
import SwiftUI

/// 启动页最上面安静的一行，同时只写一句（见 `StartPageSubscriptionHint`）：
/// 「明天扣费　Netflix　¥68　›」「3 天后扣费　网易云音乐　¥15　›」「账本里像订阅　爱奇艺 VIP 等 3 个　¥70/月　›」。
///
/// 只用墨色文字，不垫卡片、不加颜色；金额藏着（记账页汇总框的眼睛关着）时不写金额。
/// 扣费那句点开这个订阅（`chargeRoute` 给出各 Tab 自己的去处），像订阅那句点开候选清单。
struct StartPageSubscriptionHintRow<Route: Hashable>: View {
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var ledgerCurrencyCode
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// 要写的那一句。
    let hint: StartPageSubscriptionHint

    /// 现在是否显示金额。
    let isAmountVisible: Bool

    /// UI 测试标识的前缀：记账页是 `home`，账户页是 `account-list`。
    let identifierPrefix: String

    /// 扣费那句点开的订阅详情在这个 Tab 里的路由。
    let chargeRoute: (UUID) -> Route

    /// 点了像订阅那句：打开候选清单。
    let onOpenLedgerFindings: () -> Void

    /// 是否写在汇总框底下的纸条上：高度跟着文字走。
    var isCompact = false

    var body: some View {
        switch hint {
        case let .charge(charge):
            TabRouteLink(value: chargeRoute(charge.subscriptionID), marksSelection: false, selectionOutset: isCompact ? 12 : 6) {
                line(label: dayTitle(charge.day), name: chargeName(charge), amount: chargeAmount(charge))
            }
            .buttonStyle(.plain)
            // 自己画了右箭头，不再叠系统的
            .navigationLinkIndicatorVisibility(.hidden)
            .accessibilityLabel(Text(spokenText(label: dayTitle(charge.day), name: chargeName(charge), amount: chargeAmount(charge))))
            .accessibilityHint(Text(text("home.subscription_charge.hint")))
            .accessibilityIdentifier("\(identifierPrefix)-subscription-charge")
        case let .ledgerCandidates(ledger):
            Button(action: onOpenLedgerFindings) {
                line(label: text("home.subscription_ledger.title"), name: ledgerName(ledger), amount: ledgerAmount(ledger))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(spokenText(
                label: text("home.subscription_ledger.title"),
                name: ledgerName(ledger),
                amount: ledgerSpokenAmount(ledger)
            )))
            .accessibilityHint(Text(text("home.subscription_ledger.hint")))
            .accessibilityIdentifier("\(identifierPrefix)-subscription-ledger")
        }
    }

    /// 一行的排版：灰色的说明、墨色的名称、衬线数字的金额和小箭头。
    ///
    /// - Parameters:
    ///   - label: 左边的说明，例如「明天扣费」「账本里像订阅」。
    ///   - name: 名称，几个时写「Netflix 等 2 个」。
    ///   - amount: 金额文字。
    private func line(label: String, name: String, amount: String) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                // 超大字号放不下一行，分行写，名称和金额都能完整显示
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        labelText(label)
                        Spacer(minLength: 0)
                        chevron
                    }
                    nameText(name)
                    if isAmountVisible {
                        amountText(amount)
                    }
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    labelText(label)
                    nameText(name)
                    Spacer(minLength: 8)
                    if isAmountVisible {
                        amountText(amount)
                    }
                    chevron
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: isCompact ? 20 : 44, alignment: .leading)
        // 纸条矮，上下多出一截可点
        .contentShape(.interaction, Rectangle().inset(by: isCompact ? -12 : 0))
    }

    /// 左边灰色的说明。
    private func labelText(_ label: String) -> some View {
        Text(label)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize()
    }

    /// 名称，几个时写「Netflix 等 2 个」。
    private func nameText(_ name: String) -> some View {
        Text(name)
            .font(.subheadline)
            .foregroundStyle(Color.primary)
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
    }

    /// 金额，和流水一样用衬线数字。
    private func amountText(_ amount: String) -> some View {
        Text(amount)
            .font(.system(.subheadline, design: .serif).monospacedDigit())
            .foregroundStyle(Color.primary)
            .lineLimit(1)
            .fixedSize()
    }

    /// 右边的小箭头。
    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }

    // MARK: - 文案

    /// 「今天扣费」「明天扣费」「3 天后扣费」。
    private func dayTitle(_ day: HomeSubscriptionCharge.Day) -> String {
        switch day {
        case .today:
            text("home.subscription_charge.today")
        case .tomorrow:
            text("home.subscription_charge.tomorrow")
        case let .inDays(days):
            String(format: text("home.subscription_charge.in_days"), locale: locale, days)
        }
    }

    /// 一个时写名称，几个时写「Netflix 等 2 个」。
    private func severalName(_ firstName: String, count: Int) -> String {
        guard count > 1 else { return firstName }
        return String(format: text("home.subscription_charge.several"), locale: locale, firstName, count)
    }

    private func chargeName(_ charge: HomeSubscriptionCharge) -> String {
        severalName(charge.firstName, count: charge.count)
    }

    private func chargeAmount(_ charge: HomeSubscriptionCharge) -> String {
        charge.totalAmount.formattedCurrency(locale: locale, currencyCode: ledgerCurrencyCode)
    }

    private func ledgerName(_ ledger: StartPageSubscriptionLedgerHint) -> String {
        severalName(ledger.firstName, count: ledger.count)
    }

    /// 「¥70/月」「¥298/年」。
    private func ledgerAmount(_ ledger: StartPageSubscriptionLedgerHint) -> String {
        let key = switch ledger.frequency {
        case .weekly: "home.subscription_ledger.per_week"
        case .quarterly: "home.subscription_ledger.per_quarter"
        case .yearly: "home.subscription_ledger.per_year"
        default: "home.subscription_ledger.per_month"
        }
        return String(format: text(key), locale: locale, formattedLedgerAmount(ledger))
    }

    /// 读屏念的金额：「每月约 ¥70」「每年 ¥298」。
    private func ledgerSpokenAmount(_ ledger: StartPageSubscriptionLedgerHint) -> String {
        let frequencyKey = switch ledger.frequency {
        case .weekly: "home.subscription_ledger.spoken.weekly"
        case .quarterly: "home.subscription_ledger.spoken.quarterly"
        case .yearly: "home.subscription_ledger.spoken.yearly"
        default: "home.subscription_ledger.spoken.monthly"
        }
        let key = ledger.isMonthlyEstimate ? "home.subscription_ledger.spoken.monthly_estimate" : frequencyKey
        return String(format: text(key), locale: locale, formattedLedgerAmount(ledger))
    }

    private func formattedLedgerAmount(_ ledger: StartPageSubscriptionLedgerHint) -> String {
        ledger.amount.formattedCurrency(locale: locale, currencyCode: ledgerCurrencyCode)
    }

    /// 读屏念的一句：说明、名称，金额显示着时再念金额。
    private func spokenText(label: String, name: String, amount: String) -> String {
        ([label, name] + (isAmountVisible ? [amount] : [])).joined(separator: ", ")
    }

    /// 按当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

extension View {
    /// 让启动页在账本里找「像订阅的支出」，并挂上候选清单的弹层。
    ///
    /// 挂在启动页（记账页或账户页）一直显示的视图上；不是启动页时传 `isEnabled: false`，不找。
    /// 找的结果存在 `UserSubscriptionLedgerFindingsStore.shared`，页面读它算出要写的那一句。
    ///
    /// - Parameters:
    ///   - isEnabled: 这一页是不是启动页。
    ///   - subscriptions: 全部订阅。
    ///   - rules: 全部周期记账。
    ///   - isFindingsPresented: 候选清单是否打开。
    func startPageSubscriptionHintHost(
        isEnabled: Bool,
        subscriptions: [UserSubscription],
        rules: [RecurringRule],
        isFindingsPresented: Binding<Bool>
    ) -> some View {
        modifier(StartPageSubscriptionHintHost(
            isEnabled: isEnabled,
            subscriptions: subscriptions,
            rules: rules,
            isFindingsPresented: isFindingsPresented
        ))
    }
}

/// 启动页在账本里找疑似订阅、打开候选清单的那部分，记账页和账户页共用。
private struct StartPageSubscriptionHintHost: ViewModifier {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.ledgerCurrencyCode) private var ledgerCurrencyCode
    @Environment(\.calendar) private var calendar
    /// 会员状态：免费版记满时点「加入」先打开会员功能演示。没注入时（预览）不锁。
    @Environment(MembershipStore.self) private var membership: MembershipStore?

    /// 这一页是不是启动页。
    let isEnabled: Bool

    /// 全部订阅。
    let subscriptions: [UserSubscription]

    /// 全部周期记账。
    let rules: [RecurringRule]

    /// 候选清单是否打开。
    @Binding var isFindingsPresented: Bool

    /// 什么变了要重新在账本里找：是不是启动页、订阅名和周期记账备注、账本币种、今天、本地数据版本。
    private struct ScanTrigger: Equatable {
        let isEnabled: Bool
        let existingNames: [String]
        let ledgerCurrencyCode: String
        let today: Int
        let dataVersion: Int
    }

    private var findings: UserSubscriptionLedgerFindingsStore { .shared }

    func body(content: Content) -> some View {
        let existingNames = UserSubscriptionLedgerScan.existingNames(subscriptions: subscriptions, rules: rules)
        let today = TransactionDay.encode(.now, calendar: calendar)
        content
            .task(id: ScanTrigger(
                isEnabled: isEnabled,
                existingNames: existingNames,
                ledgerCurrencyCode: ledgerCurrencyCode,
                today: today,
                dataVersion: findings.dataVersion
            )) {
                guard isEnabled else { return }
                await findings.refresh(
                    container: modelContext.container,
                    ledgerCurrencyCode: ledgerCurrencyCode,
                    existingNames: existingNames,
                    today: today
                )
            }
            // 和订阅页打开的是同一张清单：「加入」打开填好的编辑页，「不是」划掉，全部处理完自动关上
            .sheet(isPresented: $isFindingsPresented) {
                NavigationStack {
                    UserSubscriptionLedgerCandidatesView(
                        candidates: findings.candidates,
                        isAtFreeLimit: isAtFreeLimit,
                        onResolve: { findings.resolve($0) }
                    )
                }
            }
    }

    /// 免费版是否已经记满，和订阅页同一个判断。
    private var isAtFreeLimit: Bool {
        guard let membership else { return false }
        return !MembershipLimits.canAddSubscription(
            existingCount: MembershipLimits.countedSubscriptions(subscriptions),
            isMember: membership.isMember
        )
    }
}
