import Observation
import SwiftUI

/// 打开「默认记到这本」的请求。
struct SmallLedgerDefaultRequest: Identifiable {
    let id = UUID()

    /// 要设的那本。
    let ledger: SmallLedgerShelf.OpenLedger

    /// 是不是点了「改成记到这本」：弹层站稳后直接打开。
    var turnsOn = false
}

/// 小账本页面上要不要打开「默认记到这本」。
///
/// 单独拿出来，开关弹层时只有挂弹层的那一层重新计算，整页的账不用跟着再算一遍。
@Observable
final class SmallLedgerDefaultPresenter {
    /// 正打开的；没打开时为 `nil`。
    var request: SmallLedgerDefaultRequest?
}

/// 挂「默认记到这本」那一层。
struct SmallLedgerDefaultSheetHost: ViewModifier {
    /// 要不要打开。
    @Bindable var presenter: SmallLedgerDefaultPresenter

    func body(content: Content) -> some View {
        content.sheet(item: $presenter.request) { request in
            SmallLedgerDefaultSheet(ledger: request.ledger, turnsOnWhenShown: request.turnsOn)
        }
    }
}

/// 小账本页面上的一行「默认记到这本」，右边写着「关」或「到 1月10日」。
///
/// 自己去读设置，改了只重画这一行。
struct SmallLedgerDefaultRow: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar

    /// 正在看的那本。
    let ledger: SmallLedgerShelf.OpenLedger

    /// 点了要打开的那一层。
    let presenter: SmallLedgerDefaultPresenter

    /// 记着设置的地方。
    @State private var shelf = SmallLedgerShelf.shared

    var body: some View {
        let today = TransactionDay.encode(.now, calendar: calendar)
        let period = shelf.defaultPeriod.flatMap { $0.ledger.id == ledger.id && $0.endDay >= today ? $0 : nil }
        Button {
            presenter.request = SmallLedgerDefaultRequest(ledger: ledger)
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(text("smallLedger.default.title"))
                        .foregroundStyle(Color.primary)
                    Text(text("smallLedger.default.row.detail"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Text(period.map { SmallLedgerDefaultDays.status(of: $0, today: today, calendar: calendar, locale: locale) }
                    ?? text("smallLedger.default.off"))
                    .font(.subheadline.weight(period == nil ? .regular : .semibold))
                    .foregroundStyle(period == nil ? Color.secondary : Color.primary)
                    .multilineTextAlignment(.trailing)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 8)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("small-ledger-default")
    }

    /// 按应用当前语言解析文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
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

    /// 点了要打开的那一层。
    let presenter: SmallLedgerDefaultPresenter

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
        .task(id: Trigger(entry: entry, isVisible: scenePhase == .active && presenter.request == nil)) {
            guard scenePhase == .active, presenter.request == nil, shown != entry,
                  // 回到这一页、弹层落下以后再动，看得清
                  (try? await Task.sleep(for: .milliseconds(350))) != nil
            else { return }
            withAnimation(HomeHintMotion.dismissal(reduceMotion: reduceMotion)) { shown = entry }
        }
    }

    /// 点了纸条：打开那一层，直接改成记到这本。
    private func open() {
        presenter.request = SmallLedgerDefaultRequest(ledger: ledger, turnsOn: true)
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
