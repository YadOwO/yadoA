import SwiftUI

/// 一行「默认记到这本」，右边写着「关」或「到 1月10日」；在「账本设置」和空账本的页面上。
///
/// 自己去读设置，改了只重画这一行。
struct SmallLedgerDefaultRow: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar

    /// 正在看的那本。
    let ledger: SmallLedgerShelf.OpenLedger

    /// 点了这一行。
    let onOpen: () -> Void

    /// 记着设置的地方。
    @State private var shelf = SmallLedgerShelf.shared

    var body: some View {
        let today = TransactionDay.encode(.now, calendar: calendar)
        let period = shelf.defaultPeriod(for: ledger.id, today: today)
        Button(action: onOpen) {
            SmallLedgerRowLabel(
                title: AccountLocalization.string("smallLedger.default.title", locale: locale),
                detail: AccountLocalization.string("smallLedger.default.row.detail", locale: locale),
                value: period.map { SmallLedgerDefaultDays.status(of: $0, today: today, calendar: calendar, locale: locale) }
                    ?? AccountLocalization.string("smallLedger.default.off", locale: locale),
                isOn: period != nil
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("small-ledger-default")
    }
}

/// 汇总框里的一小行「默认记到这本，到 1月10日」：开着时才有，免得收进「账本设置」以后忘了；点了去改。
struct SmallLedgerDefaultNote: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar

    /// 正在看的那本。
    let ledger: SmallLedgerShelf.OpenLedger

    /// 点了这一行。
    let onOpen: () -> Void

    /// 记着设置的地方。
    @State private var shelf = SmallLedgerShelf.shared

    var body: some View {
        let today = TransactionDay.encode(.now, calendar: calendar)
        if let period = shelf.defaultPeriod(for: ledger.id, today: today) {
            Button(action: onOpen) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(Color(.ledgerRed))
                        .frame(width: 5, height: 5)
                        .accessibilityHidden(true)
                    Text(AccountLocalization.formatted(
                        "smallLedger.default.here",
                        value: SmallLedgerDefaultDays.status(of: period, today: today, calendar: calendar, locale: locale),
                        locale: locale
                    ))
                    .font(.subheadline)
                    .multilineTextAlignment(.leading)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                // 大字号换成两行时，离上下两行也留出空
                .padding(.vertical, 8)
                .frame(minHeight: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // 点的地方高，字离上下两行近
            .padding(.top, 2)
            .padding(.bottom, -8)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("small-ledger-default-note")
        }
    }
}

/// 框底下露出来的小纸条：翻开着这本，刚才截图或在别的页说的却进了日常，问要不要改成记到这本。
///
/// 每一本只提醒一次：点了、点「×」收起了，以后都不再写；没理它，过了今天自己收起。
struct SmallLedgerMissedSlip: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase

    /// 正在看的那本。
    let ledger: SmallLedgerShelf.OpenLedger

    /// 页面上弹着哪一层：点了纸条打开「默认记到这本」，有弹层盖着时纸条先不动。
    let presenter: SmallLedgerPagePresenter

    /// 记着设置的地方。
    @State private var shelf = SmallLedgerShelf.shared

    /// 正写在纸条上的；没有时不露纸条。
    @State private var shown: SmallLedgerShelf.MissedEntry?

    /// 什么变了要重新看露不露。
    private struct Trigger: Equatable {
        /// 该提醒的一笔。
        let entry: SmallLedgerShelf.MissedEntry?

        /// 是不是看得见：在前台、没被弹层盖着。看不见时先不动，免得动画白播。
        let isVisible: Bool
    }

    var body: some View {
        let entry = shelf.missedEntry(for: ledger.id)
        let isCompact = !dynamicTypeSize.isAccessibilitySize
        VStack(spacing: 0) {
            if let shown {
                DismissibleHint(identifierPrefix: "small-ledger", isCompact: isCompact, onDismiss: dismiss) {
                    HomeActionHintRow(
                        title: AccountLocalization.string(
                            shown.source == .screenshot
                                ? "smallLedger.default.missed.screenshot" : "smallLedger.default.missed.voice",
                            locale: locale
                        ),
                        actionKey: "smallLedger.default.missed.action",
                        isCompact: isCompact,
                        onOpen: open
                    ) {
                        Image(systemName: shown.source == .screenshot ? "viewfinder" : "mic")
                            .font(.subheadline)
                            .foregroundStyle(Color.primary)
                    }
                    .accessibilityIdentifier("small-ledger-missed")
                }
                .hintSlipPaper()
                .transition(.move(edge: .top))
            }
        }
        .task(id: Trigger(entry: entry, isVisible: scenePhase == .active && presenter.sheet == nil)) {
            guard scenePhase == .active, presenter.sheet == nil, shown != entry,
                  // 回到这一页、弹层落下以后再动，看得清
                  (try? await Task.sleep(for: .milliseconds(350))) != nil
            else { return }
            withAnimation(HomeHintMotion.dismissal(reduceMotion: reduceMotion)) { shown = entry }
        }
    }

    /// 点了纸条：打开那一层，直接改成记到这本。
    private func open() {
        presenter.sheet = .defaultPeriod(turnsOn: true)
        shelf.finishReminding(about: ledger.id)
    }

    /// 点了「×」：收起，这一本以后不再提醒。
    private func dismiss() {
        withAnimation(HomeHintMotion.dismissal(reduceMotion: reduceMotion)) { shown = nil }
        shelf.finishReminding(about: ledger.id)
    }
}

/// 「多账本」那一排本子底下的一行：正默认记到哪本、到哪天；没开时不写。点了去改。
struct SmallLedgerDefaultLine: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar

    /// 点了，带上开着的那本。
    let onOpen: (SmallLedgerShelf.OpenLedger) -> Void

    /// 记着设置的地方。
    @State private var shelf = SmallLedgerShelf.shared

    var body: some View {
        let today = TransactionDay.encode(.now, calendar: calendar)
        if let period = shelf.defaultPeriod, period.endDay >= today {
            Button { onOpen(period.ledger) } label: {
                Text(line(for: period, today: today))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 30)
            .padding(.top, 8)
            .accessibilityIdentifier("small-ledger-default-line")
        }
    }

    /// 「默认记到日本旅行，到 1月10日」，账本名写重一点。
    private func line(for period: SmallLedgerShelf.DefaultPeriod, today: Int) -> AttributedString {
        var line = AttributedString(
            SmallLedgerDefaultDays.line(for: period, today: today, calendar: calendar, locale: locale)
        )
        if let range = line.range(of: period.ledger.name) {
            line[range].foregroundColor = .primary
            line[range].font = .footnote.weight(.semibold)
        }
        return line
    }
}
