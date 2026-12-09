import SwiftUI

/// 月历顶部的月份切换条：左右翻月、点年月打开 `HomeMonthPickerView` 滚轮、偏离本月时一键回到本月。
struct UserSubscriptionCalendarMonthBar: View {
    @Environment(\.locale) private var locale

    /// 当前展示月份的已本地化年月标题。
    let formattedMonth: String

    /// 当前展示的是否就是今天所在的月份。
    let isCurrentMonth: Bool

    /// 翻到上个月。
    let onPrevious: () -> Void

    /// 翻到下个月。
    let onNext: () -> Void

    /// 点击月份标题打开月份滚轮选择器。
    let onPickMonth: () -> Void

    /// 回到今天所在的自然月。
    let onReturnToCurrentMonth: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onPrevious) {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(AccountLocalization.string("chart.time.previous", locale: locale))
            .accessibilityIdentifier("subscription-calendar-previous")

            Spacer(minLength: 4)

            HStack(spacing: 10) {
                Button(action: onPickMonth) {
                    HStack(spacing: 6) {
                        Text(formattedMonth)
                            .font(.system(.headline, design: .serif))
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    AccountLocalization.formatted(
                        "home.month.selector.accessibility",
                        value: formattedMonth,
                        locale: locale
                    )
                )
                .accessibilityIdentifier("subscription-calendar-month-picker")

                if !isCurrentMonth {
                    Button(action: onReturnToCurrentMonth) {
                        Text(AccountLocalization.string("subscription.calendar.return_today", locale: locale))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.accentColor.opacity(0.09), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("subscription-calendar-return-today")
                }
            }

            Spacer(minLength: 4)

            Button(action: onNext) {
                Image(systemName: "chevron.right")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(AccountLocalization.string("chart.time.next", locale: locale))
            .accessibilityIdentifier("subscription-calendar-next")
        }
        .foregroundStyle(Color.primary)
    }
}

/// 订阅月历 7 列手账网格：无扣费日写衬线日号，有扣费日铺迷你纸质小方砖（多笔叠底卡与数量角标，今天加账本红底杠，已扣点红章圆点）。
struct UserSubscriptionCalendarGridView: View {
    @Environment(\.locale) private var locale
    @Environment(\.ledgerCurrencyCode) private var ledgerCurrencyCode

    /// 月历整个月的投影数据。
    let presentation: UserSubscriptionCalendarMonthPresentation

    /// 当前选中的 `YYYYMMDD` 业务日。
    let selectedTransactionDay: Int

    /// 用户点选某一天时的回调。
    let onSelectDay: (Int) -> Void

    /// 七列等宽网格。
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 5), count: 7)

    var body: some View {
        VStack(spacing: 10) {
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(Array(presentation.weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                    Text(symbol)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 2)
                        .accessibilityHidden(true)
                }

                ForEach(0..<presentation.leadingBlankCount, id: \.self) { _ in
                    Color.clear
                        .frame(height: 50)
                        .accessibilityHidden(true)
                }

                ForEach(presentation.days) { cell in
                    dayCellButton(cell)
                }
            }
            .id(presentation.month)
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color(.paperSurface).opacity(0.65))
            HandDrawnBox(cornerRadius: 20, seed: 403)
                .stroke(
                    Color.primary.opacity(0.42),
                    style: StrokeStyle(lineWidth: 1.15, lineCap: .round, lineJoin: .round)
                )
        }
        .animation(.snappy(duration: 0.22), value: presentation.month)
        .appHaptic(.selection, trigger: selectedTransactionDay)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("subscription-calendar-grid")
    }

    /// 单个日期格按钮。
    private func dayCellButton(_ cell: UserSubscriptionCalendarDayCell) -> some View {
        let isSelected = cell.transactionDay == selectedTransactionDay

        return Button {
            onSelectDay(cell.transactionDay)
        } label: {
            VStack(spacing: 3) {
                ZStack {
                    if let primary = cell.occurrences.first {
                        chargeTile(cell: cell, primary: primary, isSelected: isSelected)
                    } else {
                        emptyDayTile(cell: cell, isSelected: isSelected)
                    }
                }
                .frame(height: 42)
                .frame(maxWidth: .infinity)

                // 今天底部划一道短账本红横杠，与选中框互不遮挡
                Capsule()
                    .fill(Color(.ledgerRed))
                    .frame(width: 14, height: 2.4)
                    .opacity(cell.isToday ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .frame(height: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // 会员功能演示里“手指”点日子用的目标，和自动化标识一致
        .featureDemoTapTarget("subscription-calendar-day-\(cell.day)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel(for: cell))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("subscription-calendar-day-\(cell.day)")
    }

    /// 没有扣费安排的日子：只写衬线数字，选中时圈一笔手绘墨圈。
    private func emptyDayTile(cell: UserSubscriptionCalendarDayCell, isSelected: Bool) -> some View {
        ZStack {
            if isSelected {
                HandDrawnBlob(seed: UInt64(cell.transactionDay))
                    .fill(Color.primary.opacity(0.09))
                    .padding(3)
                HandDrawnBlob(seed: UInt64(cell.transactionDay) &+ 1)
                    .stroke(Color.primary.opacity(0.75), lineWidth: 1.25)
                    .padding(3)
            }
            Text(cell.day.formatted(.number.locale(locale)))
                .font(.system(.subheadline, design: .serif, weight: isSelected || cell.isToday ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(cell.isToday ? Color(.ledgerRed) : Color.secondary)
        }
    }

    /// 有扣费安排的日子：铺一张迷你纸片方砖，多笔时背后错开垫一张底卡并标出笔数。
    private func chargeTile(
        cell: UserSubscriptionCalendarDayCell,
        primary: UserSubscriptionOccurrencePresentation,
        isSelected: Bool
    ) -> some View {
        let count = cell.occurrences.count
        let tileShape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let borderColor: Color = if isSelected {
            Color.primary
        } else if cell.isToday {
            Color(.ledgerRed).opacity(0.85)
        } else {
            Color.primary.opacity(0.26)
        }

        return ZStack {
            if count >= 2 {
                // 同一天有两笔及以上扣费时，背后微微歪斜垫一张纸片表达叠放
                tileShape
                    .fill(Color(.paperBackground))
                    .overlay {
                        tileShape.stroke(Color.primary.opacity(0.22), lineWidth: 0.9)
                    }
                    .frame(width: 35, height: 35)
                    .rotationEffect(.degrees(7))
                    .offset(x: 2.5, y: -1.5)
            }

            tileShape
                .fill(Color(.paperSurface))
                .shadow(color: Color.black.opacity(isSelected ? 0.1 : 0.04), radius: isSelected ? 4 : 2, y: 1)
                .overlay {
                    tileShape.stroke(borderColor, lineWidth: isSelected ? 1.7 : (cell.isToday ? 1.35 : 0.95))
                }
                .overlay(alignment: .topLeading) {
                    Text(cell.day.formatted(.number.locale(locale)))
                        .font(.system(size: 8.5, weight: .medium, design: .serif).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.leading, 3.5)
                        .padding(.top, 2)
                }
                .overlay {
                    Text(primary.monogram)
                        .font(.system(size: 15, weight: .semibold, design: .serif))
                        .foregroundStyle(cell.isToday ? Color(.ledgerRed) : Color.primary)
                        .offset(y: 2)
                }
                .overlay(alignment: .topTrailing) {
                    if count >= 2 {
                        Text(count.formatted(.number.locale(locale)))
                            .font(.system(size: 9, weight: .bold, design: .serif).monospacedDigit())
                            .foregroundStyle(Color(.paperSurface))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.accentColor, in: Capsule())
                            .offset(x: 4, y: -4)
                    } else if cell.isAllPaid {
                        // 单笔且已扣过费的日子右上角点一粒账本红印泥点
                        Circle()
                            .fill(Color(.ledgerRed).opacity(0.82))
                            .frame(width: 5, height: 5)
                            .padding(3.5)
                    }
                }
                .frame(width: 36, height: 36)
        }
    }

    /// 朗读完整日期、今天标记、扣费笔数与服务名称及小计金额。
    private func accessibilityLabel(for cell: UserSubscriptionCalendarDayCell) -> String {
        var parts = [cell.spokenDate]
        if cell.isToday {
            parts.append(AccountLocalization.string("subscription.calendar.today", locale: locale))
        }
        if !cell.occurrences.isEmpty {
            let countText = String(
                format: AccountLocalization.string("subscription.month.count", locale: locale),
                locale: locale,
                cell.occurrences.count
            )
            let names = cell.occurrences.map(\.title).joined(separator: "、")
            let subtotal = cell.subtotalAmount.formattedCurrency(locale: locale, currencyCode: ledgerCurrencyCode)
            parts.append("\(countText)，\(names)，\(subtotal)")
        }
        return parts.joined(separator: "，")
    }
}
