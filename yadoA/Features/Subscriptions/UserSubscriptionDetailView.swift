import SwiftData
import SwiftUI

/// 一条订阅的详情：点订阅先到这里，要改再点右上角「编辑」。
///
/// 最上面一张手绘票据写最常看的：服务图标、名字、每期多少钱、一句状态，下面三个数（累计已付、订了多久、每年约）。
/// 往下依次是扣费记录（先给最近 4 笔）、价格变化（有才出现）、收着的「怎么退订」、一张写渠道和提醒的小卡，
/// 订阅中、试用中的最后有「我已取消」。推算出来的数前面写「约」，每一笔写「推算」。规则见 `docs/rules/subscription-rules.md`「详情页」。
///
/// 页面按订阅 UUID 读数据：编辑、撤销、同步改了它，这里跟着变；订阅被删掉时自己关掉。
struct UserSubscriptionDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.tabDetailClose) private var closeDetail
    @Environment(\.locale) private var locale

    /// 这条订阅；删掉后为空。
    @Query private var matches: [UserSubscription]

    /// 一打开就展开「怎么退订」：从试用提醒上的「去取消」进来时。
    private let expandsCancelGuide: Bool

    /// 创建详情页。
    ///
    /// - Parameters:
    ///   - subscriptionID: 订阅 UUID。
    ///   - expandsCancelGuide: 一打开就展开「怎么退订」。
    init(subscriptionID: UUID, expandsCancelGuide: Bool = false) {
        self.expandsCancelGuide = expandsCancelGuide
        _matches = Query(filter: #Predicate<UserSubscription> { subscription in
            subscription.id == subscriptionID
        })
    }

    var body: some View {
        Group {
            if let subscription = matches.first {
                UserSubscriptionDetailContent(
                    subscription: subscription,
                    ruleID: subscription.recurringRuleID,
                    expandsCancelGuide: expandsCancelGuide
                )
            } else {
                ContentUnavailableView {
                    Label(text("subscription.detail.missing.title"), systemImage: "ticket")
                } description: {
                    Text(text("subscription.detail.missing.message"))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .paperPage()
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .onChange(of: matches.isEmpty) { wasEmpty, isEmpty in
            // 在编辑页里删了、或同步来的删除：等编辑页收好再关掉自己
            guard !wasEmpty, isEmpty else { return }
            Task {
                try? await Task.sleep(for: .milliseconds(400))
                close()
            }
        }
    }

    /// 关掉这一页：右栏根页面用容器的关闭动作，其余用 `dismiss()`。
    private func close() {
        if let closeDetail {
            closeDetail()
        } else {
            dismiss()
        }
    }

    /// 按当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 详情页本体：订阅已经读到以后的样子。
///
/// 周期记账规则和它记下的流水按 `ruleID` 查；打开、关掉自动记账后 `ruleID` 变了，查询跟着换。
private struct UserSubscriptionDetailContent: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.ledgerCurrencyCode) private var ledgerCurrencyCode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(PrivacyAgreementStore.self) private var privacyAgreement: PrivacyAgreementStore?
    @Environment(AuthStore.self) private var authStore: AuthStore?

    /// 提醒时刻（全局设置），信息卡里的「提醒」一行要写。
    @AppStorage(UserSubscriptionReminderPreferences.minutesKey)
    private var reminderMinutes = UserSubscriptionReminder.defaultFireMinutes

    /// 订阅。
    let subscription: UserSubscription

    /// 它管的周期记账规则；没开自动记账或规则被删了时为空。
    @Query private var linkedRules: [RecurringRule]

    /// 那条规则记下的流水，最近的在前。
    @Query private var postedEntries: [AccountTransaction]

    @Query private var accounts: [Account]
    @Query private var categories: [BookkeepingCategory]

    /// 「怎么退订」是否展开。
    @State private var isCancelGuideExpanded: Bool

    /// 扣费记录是否全部展开。
    @State private var showsAllCharges = false

    /// 正在打开的编辑页。
    @State private var editSeed: UserSubscriptionEditSeed?

    /// 是否打开「从哪天开始订的」日期滚轮。
    @State private var isStartDayPickerPresented = false

    /// 等着确认删除的价格变化。
    @State private var priceChangePendingDeletion: UserSubscriptionPriceChange?

    /// 是否显示删除价格变化的确认。
    @State private var isPriceDeletionConfirmationPresented = false

    /// 最近一次操作是否失败。
    @State private var isOperationFailed = false

    /// 页顶的轻提示（「我已取消」后带撤销）。
    @State private var toast: AppToast?

    /// 没开自动记账时查规则、流水用的 UUID：全零，不会对上任何记录。
    private static let noRuleID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))

    /// 服务图标的边长。
    private static let heroIconSize: CGFloat = 64

    /// 创建详情页本体。
    ///
    /// - Parameters:
    ///   - subscription: 订阅。
    ///   - ruleID: 它管的周期记账规则；没开自动记账时为 `nil`。
    ///   - expandsCancelGuide: 一打开就展开「怎么退订」。
    init(subscription: UserSubscription, ruleID: UUID?, expandsCancelGuide: Bool) {
        self.subscription = subscription
        let targetRuleID = ruleID ?? Self.noRuleID
        _linkedRules = Query(filter: #Predicate<RecurringRule> { rule in
            rule.id == targetRuleID
        })
        let optionalRuleID: UUID? = targetRuleID
        _postedEntries = Query(
            filter: #Predicate<AccountTransaction> { transaction in
                transaction.recurringRuleID == optionalRuleID
            },
            sort: \AccountTransaction.transactionDay,
            order: .reverse
        )
        _isCancelGuideExpanded = State(initialValue: expandsCancelGuide)
    }

    var body: some View {
        let today = TransactionDay.encode(.now, calendar: calendar)
        let mainCurrencyCode = ledgerCurrencyCode
        let latestRate: (String) -> Decimal? = { ExchangeRateStore.shared.rate(from: $0, to: mainCurrencyCode) }
        let hasAutoBookkeeping = !linkedRules.isEmpty
        let payments = UserSubscriptionChargeHistory.summary(
            for: subscription,
            postedCharges: postedCharges,
            hasAutoBookkeeping: hasAutoBookkeeping,
            today: today,
            ledgerCurrencyCode: ledgerCurrencyCode,
            latestRate: latestRate,
            calendar: calendar
        )
        let canMarkCancelled = UserSubscriptionQuickCancel.isAvailable(for: subscription, today: today)
        let history = subscription.priceHistory

        List {
            Section {
                hero(today: today, payments: payments, latestRate: latestRate)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 6, leading: 2, bottom: 10, trailing: 2))
            } footer: {
                if subscription.isFromNewerVersion {
                    Text(text("subscription.edit.newerVersion"))
                }
            }

            chargesSection(payments: payments, today: today, hasAutoBookkeeping: hasAutoBookkeeping)

            if !history.isEmpty {
                priceSection(history: history, today: today)
            }

            if canMarkCancelled {
                Section {
                    UserSubscriptionCancelGuideView(
                        channel: subscription.channel,
                        guide: UserSubscriptionCancelGuide.guide(for: subscription.channel, website: website),
                        isExpanded: $isCancelGuideExpanded,
                        suggestsMarkingCancelled: true
                    )
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 8, leading: 2, bottom: 4, trailing: 2))
                }
            }

            Section {
                infoCard(today: today)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 8, leading: 2, bottom: 4, trailing: 2))
            }

            if canMarkCancelled {
                Section {
                    markCancelledButton(hasAutoBookkeeping: hasAutoBookkeeping)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 10, leading: 2, bottom: 12, trailing: 2))
                }
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.top, 4, for: .scrollContent)
        .readableListWidth()
        .paperPage()
        // 取消、撤销、改了价格后，整页的行跟着淡入淡出
        .animation(.easeOut(duration: 0.2), value: subscription.statusRawValue)
        .animation(.easeOut(duration: 0.2), value: history.count)
        .navigationTitle(text("subscription.detail.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    openEditor()
                } label: {
                    Label(text("subscription.detail.edit"), systemImage: "pencil")
                }
                .accessibilityIdentifier("subscription-detail-edit")
            }
        }
        .appToast($toast)
        .task(id: subscription.name) {
            await refreshServiceIcon()
        }
        .sheet(item: $editSeed) { seed in
            NavigationStack {
                UserSubscriptionEditView(seed: seed, calendar: calendar, locale: locale)
            }
        }
        .sheet(isPresented: $isStartDayPickerPresented) {
            UserSubscriptionStartDaySheet(
                initialDay: subscription.startDay ?? payments.records.last?.day
                    ?? TransactionDay.encode(subscription.createdAt, calendar: calendar),
                today: today,
                canClear: subscription.startDay != nil,
                onSave: setStartDay
            )
        }
        .confirmationDialog(
            text("subscription.detail.price.delete.title"),
            isPresented: $isPriceDeletionConfirmationPresented,
            titleVisibility: .visible,
            presenting: priceChangePendingDeletion
        ) { change in
            Button(text("subscription.detail.price.delete.confirm"), role: .destructive) {
                deletePriceChange(change)
            }
            .accessibilityIdentifier("subscription-detail-price-delete-confirm")
            Button(text("common.cancel"), role: .cancel) {}
        } message: { _ in
            Text(text("subscription.detail.price.delete.message"))
        }
        .alert(text("subscription.operation_failed"), isPresented: $isOperationFailed) {
            Button(text("common.close"), role: .cancel) {}
        }
    }

    // MARK: - 首屏票据

    /// 最上面的手绘票据：图标、名字、每期价格、一句状态，下面三个数。
    private func hero(
        today: Int,
        payments: UserSubscriptionPaymentSummary,
        latestRate: (String) -> Decimal?
    ) -> some View {
        let status = UserSubscriptionDetailPresentation.statusLine(
            for: subscription,
            today: today,
            locale: locale,
            calendar: calendar
        )
        let amount = UserSubscriptionListPresentation.amountPresentation(
            for: subscription,
            ledgerCurrencyCode: ledgerCurrencyCode,
            latestRate: latestRate,
            locale: locale
        )
        return VStack(spacing: 0) {
            SubscriptionServiceIcon(iconURL: heroIconURL, size: Self.heroIconSize, animatesArrival: true) {
                Image(systemName: subscription.category.symbolName)
                    .font(.title2.weight(.medium))
                    .foregroundStyle(.tint)
                    .frame(width: Self.heroIconSize, height: Self.heroIconSize)
                    .background {
                        HandDrawnBlob(seed: subscription.category.rawValue.handDrawnSeed)
                            .fill(Color.accentColor.opacity(0.08))
                    }
            }
            .frame(width: Self.heroIconSize, height: Self.heroIconSize)
            .padding(.bottom, 10)

            VStack(spacing: 6) {
                Text(subscription.name)
                    .font(.system(.title2, design: .serif))
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)

                priceLine(amount)

                Text(status.text)
                    .font(.subheadline)
                    .foregroundStyle(status.isUrgent ? Color(.ledgerRed) : Color.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 2)
                    .contentTransition(.opacity)
                    .accessibilityIdentifier("subscription-detail-status")
            }
            .accessibilityElement(children: .combine)

            HandDrawnRule(seed: 61)
                .stroke(Color.primary.opacity(0.3), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                .frame(height: 3)
                .padding(.vertical, 14)
                .accessibilityHidden(true)

            figures(today: today, payments: payments, latestRate: latestRate)

            // 来自更新版本的记录不能在这里改，免得同步时把不认识的字段写丢
            if subscription.startDay == nil, !subscription.isFromNewerVersion {
                askStartDayButton
                    .padding(.top, 10)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 22)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity)
        .background {
            // 「读」的票据用重一点的墨线，和订阅页的月度汇总框一样；直接画在纸上，不铺底色
            HandDrawnBox(cornerRadius: 20, seed: 131)
                .stroke(
                    Color.primary.opacity(0.72),
                    style: StrokeStyle(lineWidth: 1.35, lineCap: .round, lineJoin: .round)
                )
        }
    }

    /// 每期价格：外币写原币，下面一行写按今天的汇率折成的主货币。
    private func priceLine(_ amount: UserSubscriptionTicketAmount) -> some View {
        VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: amount.secondaryForeignText ?? amount.primaryText)
                    .font(.system(.largeTitle, design: .serif, weight: .medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                    .contentTransition(reduceMotion ? ContentTransition.identity : ContentTransition.numericText())
                if let frequency = subscription.frequency {
                    Text(text(frequency.titleKey))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            if amount.secondaryForeignText != nil {
                Text(AccountLocalization.formatted("subscription.detail.converted", value: amount.primaryText, locale: locale))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .contentTransition(reduceMotion ? ContentTransition.identity : ContentTransition.numericText())
            }
        }
    }

    /// 三个数：累计已付、订了多久（填了开始日才有）、每年约（订阅中、试用中才有）。
    @ViewBuilder
    private func figures(
        today: Int,
        payments: UserSubscriptionPaymentSummary,
        latestRate: (String) -> Decimal?
    ) -> some View {
        let items = figureItems(today: today, payments: payments, latestRate: latestRate)
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(items) { figure($0) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(items) { item in
                        figure(item)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(items) { figure($0) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// 票据里的一个数。
    private struct FigureItem: Identifiable {
        /// 区分几个数，也用作无障碍标识的后缀。
        let id: String

        /// 小标题。
        let title: String

        /// 数值文字。
        let value: String

        /// 数值，给数字滚动用。
        let numericValue: Double?

        /// 数值下面的小字。
        let caption: String?
    }

    /// 算出要显示的几个数。
    private func figureItems(
        today: Int,
        payments: UserSubscriptionPaymentSummary,
        latestRate: (String) -> Decimal?
    ) -> [FigureItem] {
        let phase = subscription.phase(today: today)
        var items: [FigureItem] = []

        let paidText = payments.total.formattedCurrency(locale: locale, currencyCode: ledgerCurrencyCode)
        var paidCaption: String?
        if payments.isSinceRecording {
            paidCaption = text("subscription.detail.paid.since_recording")
        } else if phase.isTrialPhase, payments.records.isEmpty {
            paidCaption = text("subscription.detail.paid.in_trial")
        }
        items.append(
            FigureItem(
                id: "paid",
                title: text("subscription.detail.paid"),
                value: payments.isEstimated
                    ? AccountLocalization.formatted("subscription.detail.about", value: paidText, locale: locale)
                    : paidText,
                numericValue: NSDecimalNumber(decimal: payments.total).doubleValue,
                caption: paidCaption
            )
        )

        if let startDay = subscription.startDay {
            let endDay = UserSubscriptionChargeHistory.durationEndDay(for: subscription, today: today, calendar: calendar)
            let isEnded = switch phase {
            case .cancelled, .expired: true
            case .active, .trial, .unknown: false
            }
            items.append(
                FigureItem(
                    id: "duration",
                    title: text(isEnded ? "subscription.detail.duration.ended" : "subscription.detail.duration"),
                    value: UserSubscriptionDetailPresentation.durationText(
                        from: startDay,
                        to: endDay,
                        locale: locale,
                        calendar: calendar
                    ),
                    numericValue: nil,
                    caption: AccountLocalization.formatted(
                        "subscription.detail.duration.since",
                        value: UserSubscriptionDetailPresentation.fullDayText(startDay, locale: locale, calendar: calendar),
                        locale: locale
                    )
                )
            )
        }

        if phase.upcomingChargeDay != nil, let frequency = subscription.frequency {
            let yearly = UserSubscriptionSchedule.yearlyAmount(
                subscription.ledgerAmount(mainCurrencyCode: ledgerCurrencyCode, latestRate: latestRate),
                frequency: frequency
            )
            items.append(
                FigureItem(
                    id: "yearly",
                    title: text("subscription.summary.yearly"),
                    value: yearly.formattedCurrency(locale: locale, currencyCode: ledgerCurrencyCode),
                    numericValue: NSDecimalNumber(decimal: yearly).doubleValue,
                    caption: nil
                )
            )
        }
        return items
    }

    /// 一个数：小标题、衬线数字、可选的小字。
    private func figure(_ item: FigureItem) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(item.title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(item.value)
                .font(.system(.title3, design: .serif, weight: .medium))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .contentTransition(numericTransition(item.numericValue))
            if let caption = item.caption {
                Text(caption)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("subscription-detail-figure-\(item.id)")
    }

    /// 数字变化时的滚动：知道数值的按增减方向滚，减弱动态效果时不滚。
    private func numericTransition(_ value: Double?) -> ContentTransition {
        guard !reduceMotion else { return .identity }
        return value.map { .numericText(value: $0) } ?? .opacity
    }

    /// 没填开始日时轻轻问一句「从哪天开始订的？」，点了打开日期滚轮。
    private var askStartDayButton: some View {
        Button {
            isStartDayPickerPresented = true
        } label: {
            HStack(spacing: 3) {
                Text(text("subscription.detail.start_day.ask"))
                    .underline(pattern: .dash, color: Color.secondary.opacity(0.6))
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.vertical, 6)
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(text("subscription.detail.start_day.hint"))
        .accessibilityIdentifier("subscription-detail-start-day-ask")
    }

    /// 票据顶部的服务图标：离线模式、查不到时为 `nil`，显示分类图形。
    private var heroIconURL: URL? {
        guard privacyAgreement?.allowsNetwork ?? true else { return nil }
        return SubscriptionIconStore.shared.iconURL(forName: subscription.name)
    }

    /// 查图标时知道的官网；只有图标取自官网时才有。「怎么退订」的官网信用卡用它。
    private var website: String? {
        guard privacyAgreement?.allowsNetwork ?? true else { return nil }
        return SubscriptionIconStore.shared.iconSource(forName: subscription.name)?.website
    }

    // MARK: - 扣费记录

    /// 扣费记录：最近 4 笔，多的点「查看全部」；推算的每笔写「推算」，下面说明怎么推算的。
    @ViewBuilder
    private func chargesSection(
        payments: UserSubscriptionPaymentSummary,
        today: Int,
        hasAutoBookkeeping: Bool
    ) -> some View {
        let records = payments.records
        let visible = showsAllCharges ? records : Array(records.prefix(UserSubscriptionDetailPresentation.collapsedChargeCount))
        Section {
            if records.isEmpty {
                Text(text(subscription.phase(today: today).isTrialPhase
                    ? "subscription.detail.charges.empty_trial"
                    : "subscription.detail.charges.empty"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 6, trailing: 4))
            } else {
                ForEach(Array(visible.enumerated()), id: \.element.id) { index, record in
                    chargeRow(record, today: today, hasAutoBookkeeping: hasAutoBookkeeping)
                        .ledgerRow(seed: 500 + UInt64(index), showsRule: index != visible.count - 1)
                }
                if records.count > UserSubscriptionDetailPresentation.collapsedChargeCount {
                    showAllButton(count: records.count)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 2, leading: 2, bottom: 2, trailing: 2))
                }
            }
        } header: {
            SubscriptionSectionHeader(
                title: text("subscription.detail.charges"),
                trailing: records.isEmpty
                    ? nil
                    : String(format: text("subscription.month.count"), locale: locale, records.count),
                seed: 611
            )
        } footer: {
            if let footnote = chargesFootnote(payments: payments, hasAutoBookkeeping: hasAutoBookkeeping) {
                Text(footnote)
            }
        }
    }

    /// 扣费记录下面的说明：推算的说清楚怎么推算；只列了最近一部分时也说一句。
    private func chargesFootnote(payments: UserSubscriptionPaymentSummary, hasAutoBookkeeping: Bool) -> String? {
        var parts: [String] = []
        if payments.isEstimated {
            parts.append(text(hasAutoBookkeeping
                ? "subscription.detail.charges.partly_estimated_footer"
                : "subscription.detail.charges.estimated_footer"))
        }
        if payments.isTruncated {
            parts.append(text("subscription.detail.charges.truncated"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    /// 一期扣费：日期、推算标记或自动记账标记，右边金额；外币下面写原币。
    private func chargeRow(_ record: UserSubscriptionChargeRecord, today: Int, hasAutoBookkeeping: Bool) -> some View {
        let dayText = UserSubscriptionDetailPresentation.dayText(record.day, today: today, locale: locale, calendar: calendar)
        let amountText = record.ledgerAmount.formattedCurrency(locale: locale, currencyCode: ledgerCurrencyCode)
        let originalText = record.price.currencyCode == ledgerCurrencyCode
            ? nil
            : record.price.amount.formattedCurrency(locale: locale, currencyCode: record.price.currencyCode)
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(dayText)
                .foregroundStyle(Color.primary)
            if record.isEstimated {
                Text(text("subscription.detail.charges.estimated"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .overlay {
                        Capsule().stroke(Color.secondary.opacity(0.45), lineWidth: 0.6)
                    }
            } else if hasAutoBookkeeping {
                Image(systemName: "repeat")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(text("subscription.row.auto_bookkeeping"))
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 1) {
                Text(amountText)
                    .font(.system(.body, design: .serif).monospacedDigit())
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if let originalText {
                    Text(verbatim: originalText)
                        .font(.system(.caption, design: .serif).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(minHeight: 32)
        .accessibilityElement(children: .combine)
    }

    /// 「查看全部 N 笔」或「收起」。
    private func showAllButton(count: Int) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) { showsAllCharges.toggle() }
        } label: {
            HStack(spacing: 4) {
                Text(showsAllCharges
                    ? text("subscription.detail.charges.collapse")
                    : String(format: text("subscription.detail.charges.show_all"), locale: locale, count))
                Image(systemName: showsAllCharges ? "chevron.up" : "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Color.primary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("subscription-detail-show-all-charges")
    }

    // MARK: - 价格变化

    /// 价格变化：最近的在前，「2026年10月27日起 ¥19.00 → ¥25.00」；记错的左滑或长按删掉。
    private func priceSection(history: [UserSubscriptionPriceChange], today: Int) -> some View {
        let changes = Array(history.reversed())
        return Section {
            ForEach(Array(changes.enumerated()), id: \.element.id) { index, change in
                priceRow(change, today: today)
                    .ledgerRow(seed: 700 + UInt64(index), showsRule: index != changes.count - 1)
                    .modifier(PriceChangeDeleteActions(isEnabled: !subscription.isFromNewerVersion) {
                        deletePriceButton(change)
                    })
            }
        } header: {
            SubscriptionSectionHeader(title: text("subscription.detail.price.title"), trailing: nil, seed: 619)
        } footer: {
            Text(text("subscription.detail.price.footer"))
        }
    }

    /// 一条价格变化。
    private func priceRow(_ change: UserSubscriptionPriceChange, today: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(UserSubscriptionDetailPresentation.priceChangeSinceText(change, locale: locale, calendar: calendar))
                .foregroundStyle(Color.primary)
            if change.effectiveDay > today {
                Text(text("subscription.detail.price.upcoming"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(verbatim: UserSubscriptionDetailPresentation.priceChangeAmountText(change, locale: locale))
                .font(.system(.body, design: .serif).monospacedDigit())
                .foregroundStyle(Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(minHeight: 32)
        .accessibilityElement(children: .combine)
        .accessibilityActions {
            // 来自更新版本的订阅不能删价格，VoiceOver 里也不提供删除动作
            if !subscription.isFromNewerVersion {
                Button(text("subscription.detail.price.delete")) {
                    requestPriceDeletion(change)
                }
            }
        }
    }

    /// 删掉一条价格变化的按钮：只弹确认，不直接删。
    private func deletePriceButton(_ change: UserSubscriptionPriceChange) -> some View {
        Button {
            requestPriceDeletion(change)
        } label: {
            Label(text("subscription.detail.price.delete"), systemImage: "trash")
        }
    }

    // MARK: - 信息卡与操作

    /// 写渠道、提醒、自动记账、分类、开始日和备注的小卡；开始日那行点了能改。
    private func infoCard(today: Int) -> some View {
        LedgerCard(seed: 132) {
            LedgerFormRow(title: text("subscription.edit.channel")) {
                Text(text(subscription.channel.titleKey))
            }
            LedgerFormRow(title: text("subscription.edit.reminder")) {
                Text(UserSubscriptionDetailPresentation.reminderText(
                    daysBefore: subscription.phase(today: today).upcomingChargeDay == nil ? nil : subscription.reminderDaysBefore,
                    minutes: reminderMinutes,
                    locale: locale,
                    calendar: calendar
                ))
            }
            LedgerFormRow(title: text("subscription.edit.bookkeeping")) {
                Text(bookkeepingText)
                    .lineLimit(2)
            }
            LedgerFormRow(title: text("subscription.edit.category")) {
                Label(text(subscription.category.titleKey), systemImage: subscription.category.symbolName)
                    .labelStyle(.titleAndIcon)
            }
            if let startDay = subscription.startDay, subscription.isFromNewerVersion {
                // 来自更新版本的记录只展示，不能改
                LedgerFormRow(title: text("subscription.edit.start_day")) {
                    Text(UserSubscriptionDetailPresentation.fullDayText(startDay, locale: locale, calendar: calendar))
                        .foregroundStyle(Color.primary)
                }
            } else if let startDay = subscription.startDay {
                Button {
                    isStartDayPickerPresented = true
                } label: {
                    HStack(spacing: 16) {
                        Text(text("subscription.edit.start_day"))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Text(UserSubscriptionDetailPresentation.fullDayText(startDay, locale: locale, calendar: calendar))
                            .foregroundStyle(Color.primary)
                        LedgerChevron()
                    }
                    .ledgerCardRow()
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("subscription-detail-start-day")
            }
            if let note = subscription.note, !note.isEmpty {
                LedgerFormRow(title: text("subscription.edit.note")) {
                    Text(note)
                }
            }
        }
    }

    /// 自动记账一行：开着的写记到哪个账户、哪个分类；没开写「没开」。
    private var bookkeepingText: String {
        guard let rule = linkedRules.first else { return text("subscription.detail.bookkeeping.off") }
        let accountName = rule.accountID == Account.unlinkedID
            ? AccountLocalization.string("account.unlinked.name", locale: locale)
            : Account.displayNames(for: accounts, locale: locale)[rule.accountID]
        let categoryName = BookkeepingCategoryCatalog(categories: categories)
            .items(for: .expense)
            .first { $0.key == rule.categoryKey }?
            .title(locale: locale)
        let parts = [accountName, categoryName].compactMap { $0 }
        return parts.isEmpty ? text("subscription.row.auto_bookkeeping") : parts.joined(separator: " · ")
    }

    /// 「我已取消」：手绘框的次要按钮，下面一句说明点了会怎样。
    private func markCancelledButton(hasAutoBookkeeping: Bool) -> some View {
        let channel = text(subscription.channel.titleKey)
        var note = AccountLocalization.formatted("subscription.detail.mark_cancelled.note", value: channel, locale: locale)
        if hasAutoBookkeeping {
            note += text("subscription.detail.mark_cancelled.note_bookkeeping")
        }
        return VStack(spacing: 8) {
            Button {
                markCancelled()
            } label: {
                Label(text("subscription.action.mark_cancelled"), systemImage: "checkmark")
                    .font(.body.weight(.medium))
                    .foregroundStyle(Color.primary)
                    .frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(UserSubscriptionOutlineButtonStyle(seed: 151))
            .accessibilityHint(note)
            .accessibilityIdentifier("subscription-detail-mark-cancelled")

            Text(note)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
        }
    }

    // MARK: - 动作

    /// 自动记账记下的流水，换成扣费记录用的样子。
    private var postedCharges: [UserSubscriptionPostedCharge] {
        postedEntries.compactMap { entry in
            guard let amount = entry.amount else { return nil }
            return UserSubscriptionPostedCharge(
                id: entry.id,
                day: entry.transactionDay,
                amount: amount,
                foreign: entry.foreignAmount
            )
        }
    }

    /// 打开编辑页。
    private func openEditor() {
        do {
            editSeed = try .edit(subscription, context: modelContext)
        } catch {
            AppHaptics.play(.error)
            isOperationFailed = true
        }
    }

    /// 「我已取消」：标成已取消，页顶弹一条带撤销的提示。
    private func markCancelled() {
        do {
            toast = try UserSubscriptionQuickCancel.perform(
                subscriptionID: subscription.id,
                container: modelContext.container,
                locale: locale,
                calendar: calendar
            ) {
                isOperationFailed = true
            }
            withAnimation(.easeOut(duration: 0.2)) {
                isCancelGuideExpanded = false
            }
        } catch {
            AppHaptics.play(.error)
            isOperationFailed = true
        }
    }

    /// 存开始订阅的日子；`nil` 表示清掉。
    private func setStartDay(_ day: Int?) {
        do {
            try LocalUserSubscriptionRepository(container: modelContext.container).setStartDay(day, id: subscription.id)
            AppHaptics.play(.success)
        } catch {
            AppHaptics.play(.error)
            isOperationFailed = true
        }
    }

    /// 点了删除一条价格变化：先问一句。来自更新版本的记录不能删。
    private func requestPriceDeletion(_ change: UserSubscriptionPriceChange) {
        guard !subscription.isFromNewerVersion else { return }
        priceChangePendingDeletion = change
        isPriceDeletionConfirmationPresented = true
    }

    /// 确认后删掉一条价格变化。
    private func deletePriceChange(_ change: UserSubscriptionPriceChange) {
        do {
            try LocalUserSubscriptionRepository(container: modelContext.container)
                .deletePriceChange(change, id: subscription.id)
            AppHaptics.play(.destructive)
        } catch {
            AppHaptics.play(.error)
            isOperationFailed = true
        }
    }

    /// 从通知、AI 对话直接进来时订阅页可能还没查过图标：到时间了按名字查一次（只发名字和地区）。
    ///
    /// 名单不用登录也更新，按名字查要登录；离线模式下都不做。失败静默，照旧显示分类图形。
    private func refreshServiceIcon() async {
        guard privacyAgreement?.allowsNetwork ?? true else { return }
        await SubscriptionIconCatalog.shared.refreshIfNeeded(isSignedIn: authStore?.isAuthenticated ?? false)
        guard let authStore, authStore.isAuthenticated else { return }
        let api = SubscriptionIconAPI(accessToken: { try await authStore.accessTokenForAIService() })
        await SubscriptionIconStore.shared.refresh(
            names: [subscription.name],
            region: SubscriptionIconStore.currentRegion,
            api: api
        )
    }

    /// 按当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

private extension UserSubscriptionPhase {
    /// 是不是还在试用期里。
    var isTrialPhase: Bool {
        if case .trial = self { return true }
        return false
    }
}

/// 价格变化行的左滑和长按删除：来自更新版本的订阅不能改，整组不挂。
private struct PriceChangeDeleteActions<DeleteButton: View>: ViewModifier {
    /// 是否允许删除；`false` 时行保持原样，不带左滑和长按菜单。
    let isEnabled: Bool

    /// 删除按钮：只弹确认，不直接删。
    @ViewBuilder let deleteButton: () -> DeleteButton

    func body(content: Content) -> some View {
        if isEnabled {
            content
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    // 后面还要确认，不用 destructive 角色，免得行先消失、取消后又闪回来
                    deleteButton()
                        .tint(Color(.ledgerRed))
                }
                .contextMenu {
                    deleteButton()
                }
        } else {
            content
        }
    }
}

/// 「从哪天开始订的」：一个日期滚轮，最晚到今天。填了开始日，累计已付和订了多久会更准。
private struct UserSubscriptionStartDaySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar

    /// 打开时滚轮停在哪天。
    let initialDay: Int

    /// 今天，滚轮的上限。
    let today: Int

    /// 已经填过开始日时，可以清掉。
    let canClear: Bool

    /// 保存；参数为 `nil` 表示清掉。
    let onSave: (Int?) -> Void

    /// 滚轮上的日子。
    @State private var date = Date.now

    var body: some View {
        let todayDate = TransactionDay.date(from: today, calendar: calendar) ?? .now
        NavigationStack {
            VStack(spacing: 12) {
                DatePicker(
                    text("subscription.edit.start_day"),
                    selection: $date,
                    in: ...todayDate,
                    displayedComponents: .date
                )
                .datePickerStyle(.wheel)
                .labelsHidden()
                .accessibilityIdentifier("subscription-start-day-picker")

                Text(text("subscription.detail.start_day.footer"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 24)

                if canClear {
                    Button(text("subscription.detail.start_day.clear")) {
                        onSave(nil)
                        dismiss()
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("subscription-start-day-clear")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.top, 8)
            .paperPage()
            .navigationTitle(text("subscription.detail.start_day.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(text("common.cancel"), systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(text("common.save"), systemImage: "checkmark") {
                        onSave(TransactionDay.encode(date, calendar: calendar))
                        dismiss()
                    }
                    .accessibilityIdentifier("subscription-start-day-save")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear {
            let initial = TransactionDay.date(from: min(initialDay, today), calendar: calendar) ?? todayDate
            date = min(initial, todayDate)
        }
    }

    /// 按当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
