import SwiftUI

/// 订阅页基础版（非会员）：顶部是每月合计和按分类的饼图，下面按下次扣费排列全部订阅；记满 3 个时最上面贴免费版上限提示。
/// 账本里找到疑似订阅、按名字新找到服务图标时，最上面再写一行，和完整版一样。
///
/// 这是「概览 | 日历」完整版之前的订阅页。顶栏、新增、编辑页、删除确认都在 `UserSubscriptionListView`，
/// 和完整版共用，这里只管列表内容。超过上限的订阅（会员到期、同步或导入来的）照常显示，也能改、能删。
struct UserSubscriptionBasicListView: View {
    @Environment(\.locale) private var locale

    /// 排好序的订阅行：在扣费的按下次扣费从近到远，其次是已取消的，已到期的放最后。
    let rows: [UserSubscriptionRowPresentation]

    /// 每月合计和饼图；没有在扣费的订阅时为 `nil`，不显示这一段。
    let summary: UserSubscriptionSummary?

    /// 免费版是否已经记满；记满时最上面贴上限提示。
    let isAtFreeLimit: Bool

    /// 账本里找到了几个疑似订阅；有的时候在最上面写一行。
    let ledgerFindingCount: Int

    /// 点那一行：打开候选清单。
    let onOpenLedgerFindings: () -> Void

    /// 刚找到图标的订阅；有的时候在最上面写一行。
    let iconFindings: [SubscriptionIconFinding]

    /// 点那一行：打开「刚找到的图标」清单。
    let onOpenIconFindings: () -> Void

    /// 点一条订阅：打开编辑页。
    let onOpen: (UUID) -> Void

    /// 左滑或长按点了删除：由页面弹出确认。
    let onDelete: (UserSubscriptionRowPresentation) -> Void

    var body: some View {
        List {
            if ledgerFindingCount > 0 {
                Section {
                    UserSubscriptionLedgerFindingRow(count: ledgerFindingCount, action: onOpenLedgerFindings)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 4, leading: 2, bottom: 4, trailing: 2))
                }
            }
            if !iconFindings.isEmpty {
                Section {
                    SubscriptionIconFindingRow(findings: iconFindings, action: onOpenIconFindings)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 4, leading: 2, bottom: 4, trailing: 2))
                }
            }
            if isAtFreeLimit {
                Section {
                    MembershipLimitCard(kind: .subscriptions)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 4, leading: 2, bottom: 4, trailing: 2))
                }
            }
            if let summary {
                Section {
                    UserSubscriptionSummaryView(summary: summary)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 8, leading: 2, bottom: 8, trailing: 2))
                } footer: {
                    Text(AccountLocalization.string("subscription.summary.footer", locale: locale))
                }
            }
            Section {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    rowView(row)
                        .ledgerRow(seed: 600 + UInt64(index), showsRule: index != rows.count - 1)
                }
            }
        }
        .contentMargins(.top, 4, for: .scrollContent)
        // 宽屏单栏时居中排成阅读宽度
        .readableContentWidth(sideMargin: ReadableContentWidth.listSideMargin)
    }

    /// 一条订阅：点开编辑，左滑或长按删除；显示着 App 图标时长按还能报「图标不对」。
    private func rowView(_ row: UserSubscriptionRowPresentation) -> some View {
        Button {
            onOpen(row.id)
        } label: {
            UserSubscriptionBasicRow(row: row)
        }
        .buttonStyle(.plain)
        .subscriptionDeleteActions(locale: locale, iconName: row.title) {
            onDelete(row)
        }
        .accessibilityIdentifier("subscription-row-\(row.id.uuidString)")
    }
}

/// 基础版的一行订阅：与周期记账的行一致，已取消和到期的变淡。
///
/// 金额和完整版的票据一样：写按今天汇率折成的主货币金额，外币订阅在下面用灰色小字附原币价格。
private struct UserSubscriptionBasicRow: View {
    @Environment(\.locale) private var locale

    /// 展示数据。
    let row: UserSubscriptionRowPresentation

    var body: some View {
        HStack(spacing: 14) {
            // 查到服务的真实 App 图标时显示图标，否则显示分类图标
            SubscriptionServiceIcon(name: row.title, size: 38) {
                Image(systemName: row.symbolName)
                    .font(.body.weight(.medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 38, height: 38)
                    .background(Color.accentColor.opacity(0.08), in: HandDrawnBlob(seed: row.id.handDrawnSeed))
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(row.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(Color.primary)
                    if row.hasAutoBookkeeping {
                        // 自动记账的订阅在标题后面带一个小的重复符号，读屏另外念出
                        Image(systemName: "repeat")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityLabel(AccountLocalization.string("subscription.row.auto_bookkeeping", locale: locale))
                    }
                }
                Text(row.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 3) {
                Text(row.formattedAmount)
                    .font(.system(.body, design: .serif).monospacedDigit())
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if let originalForeignAmountText = row.originalForeignAmountText {
                    Text(verbatim: originalForeignAmountText)
                        .font(.system(.caption, design: .serif).monospacedDigit())
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
            .layoutPriority(1)
        }
        .opacity(row.isInactive ? 0.55 : 1)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
