import SwiftData
import SwiftUI

/// 订阅页最上面的一行：账本里找到了疑似订阅时出现，点开是候选清单；没找到就不出现。
///
/// 和免费版上限提示一样是一个手绘框，墨色线条、不加底色。
struct UserSubscriptionLedgerFindingRow: View {
    @Environment(\.locale) private var locale

    /// 找到了几个疑似订阅。
    let count: Int

    /// 点开候选清单。
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "text.magnifyingglass")
                    .font(.body.weight(.medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 36, height: 36)
                    .background(Color.accentColor.opacity(0.08), in: HandDrawnBlob(seed: 71))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(String(format: text("subscription.ledger.finding.title"), locale: locale, count))
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.primary)
                        .contentTransition(.numericText())
                    Text(text("subscription.ledger.finding.detail"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .ledgerFormBorder(seed: 711)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("subscription-ledger-finding")
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 「像订阅的支出」候选清单：每个疑似订阅一张手绘卡片，写明凭什么觉得它是订阅；
/// 点「不是」划掉、以后不再提，点「加入」打开已经填好的编辑页。
///
/// 清单由订阅页传进来；加进去或划掉一个后订阅页重新算，这里跟着变，全部处理完自动关上。
struct UserSubscriptionLedgerCandidatesView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.ledgerCurrencyCode) private var ledgerCurrencyCode
    @Query private var accounts: [Account]

    /// 疑似订阅，按下一次扣费从近到远。
    let candidates: [UserSubscriptionLedgerCandidate]

    /// 免费版是否已经记满；记满时点「加入」先打开会员功能演示。
    let isAtFreeLimit: Bool

    /// 用户处理掉了一个候选（点了「不是」，或加进了订阅）：订阅页记下它，以后不再提。
    let onResolve: (UserSubscriptionLedgerCandidate) -> Void

    /// 正在打开的编辑页。
    @State private var editSeed: UserSubscriptionEditSeed?

    /// 编辑页对应的候选和要新建的订阅标识；编辑页关上后据此判断存没存。
    @State private var pendingAddition: PendingAddition?

    /// 是否打开订阅页的会员功能演示。
    @State private var isPresentingFeaturePreview = false

    /// 点了「加入」、正在编辑的那个候选。
    private struct PendingAddition {
        /// 候选。
        let candidate: UserSubscriptionLedgerCandidate

        /// 编辑页保存时用的订阅标识。
        let subscriptionID: UUID
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(text("subscription.ledger.intro"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .padding(.bottom, 4)
                ForEach(candidates) { candidate in
                    UserSubscriptionLedgerCandidateCard(
                        candidate: candidate,
                        onDismiss: { notSubscription(candidate) },
                        onAdd: { add(candidate) }
                    )
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .asymmetric(insertion: .opacity, removal: .move(edge: .leading).combined(with: .opacity))
                    )
                }
                Text(text("subscription.ledger.footer"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .padding(.top, 2)
            }
            .padding(.horizontal, 20)
            .padding(.top, 6)
            .padding(.bottom, 24)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
            .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.42, bounce: 0.12), value: candidates.map(\.key))
        }
        .paperPage()
        .navigationTitle(text("subscription.ledger.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(text("common.close"), systemImage: "xmark") { dismiss() }
            }
        }
        .onChange(of: candidates.isEmpty) { _, isEmpty in
            guard isEmpty else { return }
            // 最后一张划走的动画放完再关
            Task {
                try? await Task.sleep(for: .milliseconds(380))
                dismiss()
            }
        }
        .sheet(item: $editSeed, onDismiss: finishEditing) { seed in
            NavigationStack {
                UserSubscriptionEditView(seed: seed, calendar: calendar, locale: locale)
            }
        }
        .membershipFeaturePreview(.subscriptions, isPresented: $isPresentingFeaturePreview)
    }

    /// 点了「不是」：划掉，以后不再提。
    private func notSubscription(_ candidate: UserSubscriptionLedgerCandidate) {
        AppHaptics.play(.dismiss)
        onResolve(candidate)
    }

    /// 点了「加入」：打开填好的编辑页；免费版记满时先打开会员功能演示。
    private func add(_ candidate: UserSubscriptionLedgerCandidate) {
        guard !isAtFreeLimit else {
            isPresentingFeaturePreview = true
            return
        }
        AppHaptics.play(.tap)
        let account = accounts.first { $0.id == candidate.accountID }
        let seed = UserSubscriptionEditSeed.prefilled(
            UserSubscriptionLedgerScan.draft(for: candidate, account: account, ledgerCurrencyCode: ledgerCurrencyCode)
        )
        pendingAddition = PendingAddition(candidate: candidate, subscriptionID: seed.id)
        editSeed = seed
    }

    /// 编辑页关上后：保存了的当作处理掉了，以后不再提（用户可能改了名字，按名字已经对不上）。
    private func finishEditing() {
        guard let addition = pendingAddition else { return }
        pendingAddition = nil
        let id = addition.subscriptionID
        let descriptor = FetchDescriptor<UserSubscription>(predicate: #Predicate { $0.id == id })
        guard let count = try? modelContext.fetchCount(descriptor), count > 0 else { return }
        onResolve(addition.candidate)
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 候选清单里的一张卡片：上面写名称、理由和每期金额，下面左右两个按钮「不是」「加入」。
private struct UserSubscriptionLedgerCandidateCard: View {
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var ledgerCurrencyCode

    /// 疑似订阅。
    let candidate: UserSubscriptionLedgerCandidate

    /// 点了「不是」。
    let onDismiss: () -> Void

    /// 点了「加入」。
    let onAdd: () -> Void

    var body: some View {
        let seed = candidate.key.handDrawnSeed
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                Text(verbatim: initial)
                    .font(.system(.headline, design: .serif))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 38, height: 38)
                    .background(Color.accentColor.opacity(0.08), in: HandDrawnBlob(seed: seed))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(candidate.name)
                        .font(.body.weight(.medium))
                        .foregroundStyle(Color.primary)
                        .lineLimit(2)
                    ForEach(reasons, id: \.self) { line in
                        Text(line)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(verbatim: amountText)
                        .font(.system(.body, design: .serif).monospacedDigit())
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text(AccountLocalization.string(candidate.frequency.titleKey, locale: locale))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .layoutPriority(1)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 12)
            .accessibilityElement(children: .combine)

            HandDrawnRule(seed: seed &+ 1)
                .stroke(Color.primary.opacity(0.28), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                .frame(height: 3)
                .padding(.horizontal, 14)
                .accessibilityHidden(true)

            HStack(spacing: 0) {
                Button(action: onDismiss) {
                    Text(text("subscription.ledger.dismiss"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("subscription-ledger-dismiss-\(candidate.key)")
                HandDrawnRule(seed: seed &+ 2, axis: .vertical)
                    .stroke(Color.primary.opacity(0.28), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                    .frame(width: 3, height: 22)
                    .accessibilityHidden(true)
                Button(action: onAdd) {
                    Text(text("subscription.ledger.add"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.primary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("subscription-ledger-add-\(candidate.key)")
            }
            .padding(.vertical, 2)
        }
        .ledgerFormBorder(seed: seed &+ 3)
    }

    /// 名称的第一个字，和月历里有扣费那天的小纸片一样。
    private var initial: String {
        candidate.name.first.map { String($0).uppercased() } ?? "·"
    }

    /// 每期金额：外币记的写原币价格，其余写主货币。
    private var amountText: String {
        if let foreign = candidate.foreign, foreign.currencyCode != ledgerCurrencyCode {
            return ExchangeRateFormatting.originalAmountText(foreign, locale: locale)
        }
        return candidate.amount.formattedCurrency(locale: locale, currencyCode: ledgerCurrencyCode)
    }

    /// 凭什么觉得它是订阅：哪天扣、连续几期；变过价的再加一行。
    private var reasons: [String] {
        let schedule = [
            UserSubscriptionLedgerCandidatePresentation.whenText(for: candidate, locale: locale),
            UserSubscriptionLedgerCandidatePresentation.streakText(for: candidate, locale: locale),
        ].joined(separator: " · ")
        guard let priceChange = UserSubscriptionLedgerCandidatePresentation.priceChangeText(
            for: candidate,
            ledgerCurrencyCode: ledgerCurrencyCode,
            locale: locale
        ) else { return [schedule] }
        return [schedule, priceChange]
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 候选卡片上的几句说明，单独拿出来方便测试。
enum UserSubscriptionLedgerCandidatePresentation {
    /// 哪天扣：「每周三扣」「每月 15 号左右扣」「每年 3月12日左右扣」。
    static func whenText(for candidate: UserSubscriptionLedgerCandidate, locale: Locale) -> String {
        let next = candidate.nextChargeDay
        switch candidate.frequency {
        case .weekly:
            return AccountLocalization.formatted(
                "subscription.ledger.when.weekly",
                value: formattedDay(next, template: "EEE", locale: locale),
                locale: locale
            )
        case .yearly:
            return AccountLocalization.formatted(
                "subscription.ledger.when.yearly",
                value: formattedDay(next, template: "MMMd", locale: locale),
                locale: locale
            )
        case .quarterly:
            return String(format: AccountLocalization.string("subscription.ledger.when.quarterly", locale: locale), locale: locale, next % 100)
        default:
            return String(format: AccountLocalization.string("subscription.ledger.when.monthly", locale: locale), locale: locale, next % 100)
        }
    }

    /// 连续几期：「已连续 4 个月」。
    static func streakText(for candidate: UserSubscriptionLedgerCandidate, locale: Locale) -> String {
        let key = switch candidate.frequency {
        case .weekly: "subscription.ledger.streak.weekly"
        case .quarterly: "subscription.ledger.streak.quarterly"
        case .yearly: "subscription.ledger.streak.yearly"
        default: "subscription.ledger.streak.monthly"
        }
        return String(format: AccountLocalization.string(key, locale: locale), locale: locale, candidate.occurrenceCount)
    }

    /// 变过价时的一句：「10月3日起从 ¥15 涨到 ¥18」；价格一直没变时为 `nil`。
    static func priceChangeText(
        for candidate: UserSubscriptionLedgerCandidate,
        ledgerCurrencyCode: String,
        locale: Locale
    ) -> String? {
        guard let previous = candidate.previousAmount, let changedDay = candidate.priceChangedDay else { return nil }
        let current = candidate.foreign?.amount ?? candidate.amount
        let currencyCode = candidate.foreign?.currencyCode ?? ledgerCurrencyCode
        let key = current > previous ? "subscription.ledger.price_up" : "subscription.ledger.price_down"
        return String(
            format: AccountLocalization.string(key, locale: locale),
            locale: locale,
            formattedDay(changedDay, template: "MMMd", locale: locale),
            previous.formattedCurrency(locale: locale, currencyCode: currencyCode),
            current.formattedCurrency(locale: locale, currencyCode: currencyCode)
        )
    }

    /// 按模板格式化一个 `YYYYMMDD`，例如 `MMMd` 写成「3月12日」「Mar 12」。
    private static func formattedDay(_ day: Int, template: String, locale: Locale) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        guard let date = TransactionDay.date(from: day, calendar: calendar) else { return "" }
        return BookkeepingDateFormatting.formatter(template: template, locale: locale, calendar: calendar)
            .string(from: date)
    }
}
