import SwiftUI

/// 会话卡片中一句话的耗时面板：默认只显示一行概要，dev 环境点开展开整棵耗时树。
///
/// 只在 `VoiceTimingFeature.isSummaryVisible` 时显示（DEBUG 包和 TestFlight 包）；
/// 线上环境（DebugProd、TestFlight 包）只有总耗时、没有展开箭头，见 `AuthConfig.isVoiceTimingDetailAvailable`。
struct VoiceTurnTimingView: View {
    @Environment(\.locale) private var locale

    /// 这句话的耗时。
    let timing: VoiceTurnTiming

    /// 当前环境能不能点开耗时树；默认读环境开关，预览和测试可以直接指定。
    var isDetailAvailable = AuthConfig.isVoiceTimingDetailAvailable

    /// 是否展开耗时树。
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if isDetailAvailable {
                Button {
                    isExpanded.toggle()
                } label: {
                    summary(showsChevron: true)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("voice-turn-timing")
            } else {
                // 线上只留总耗时：不是按钮，点了没有反应
                summary(showsChevron: false)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("voice-turn-timing")
            }

            if isDetailAvailable, isExpanded {
                VoiceTimingRowsView(rows: VoiceTimingBreakdown.rows(for: timing, locale: locale))
                    .padding(10)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    /// 秒表图标加耗时的一行概要：能展开时是「总耗时 · 请求几次」，不能展开时只有总耗时。
    ///
    /// - Parameter showsChevron: 是否在行尾画展开 / 收起箭头；不能展开时不画。
    private func summary(showsChevron: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "stopwatch")
            Text(
                showsChevron
                    ? VoiceTimingBreakdown.summary(for: timing, locale: locale)
                    : VoiceTimingBreakdown.format(timing.totalMs)
            )
            .monospacedDigit()
            if showsChevron {
                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .font(.caption2.weight(.semibold))
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .contentShape(Rectangle())
    }
}

/// 耗时树的各行：名称按层级缩进，说明与耗时靠右。
struct VoiceTimingRowsView: View {
    /// 要显示的行。
    let rows: [VoiceTimingRow]

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(rows) { row in
                VoiceTimingRowView(row: row)
            }
        }
    }
}

/// 耗时树中的一行。
private struct VoiceTimingRowView: View {
    /// 这一行。
    let row: VoiceTimingRow

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(row.title)
                .foregroundStyle(primaryStyle)
                .padding(.leading, CGFloat(row.depth) * 12)
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 4)
            if let detail = row.detail {
                Text(detail)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Text(duration)
                .monospacedDigit()
                .foregroundStyle(primaryStyle)
        }
        .font(font)
        .accessibilityElement(children: .combine)
    }

    /// 最外层用主文字色，子阶段用次要文字色。
    private var primaryStyle: Color {
        row.depth == 0 ? .primary : .secondary
    }

    /// 总计行加粗。
    private var font: Font {
        row.isTotal ? .caption.weight(.semibold) : .caption
    }

    private var duration: String {
        guard let durationMs = row.durationMs else { return "-" }
        return VoiceTimingBreakdown.format(durationMs)
    }
}

/// 「我的 → 开发 → AI 过程」：最近若干句，点进去看这句话的每一步（`VoiceTurnTraceView`）；耗时可导出成文本，也可全部清空。
///
/// 导出的只有耗时，不含用户说的话。
struct VoiceTimingHistoryView: View {
    @Environment(\.locale) private var locale

    /// 耗时记录。
    var store: VoiceTimingStore = .shared

    /// 过程内容，按标识和耗时记录对上。
    var traceStore: VoiceTraceStore = .shared

    /// 是否在确认清空。
    @State private var isClearConfirmationPresented = false

    var body: some View {
        let records = Array(store.records.reversed())
        Group {
            if records.isEmpty {
                ContentUnavailableView(text("voice.timing.history.empty"), systemImage: "stopwatch")
            } else {
                List {
                    Section {
                        Text(statistics(records))
                            .font(.subheadline)
                            .monospacedDigit()
                    }
                    Section {
                        ForEach(records) { record in
                            NavigationLink {
                                VoiceTurnTraceView(timing: record, trace: traceStore.record(id: record.id))
                            } label: {
                                row(record)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(text("voice.timing.history.title"))
        .navigationBarTitleDisplayMode(.inline)
        .paperPage()
        .toolbar {
            if !records.isEmpty {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    ShareLink(item: VoiceTimingBreakdown.exportText(for: store.records, locale: locale)) {
                        Label(text("voice.timing.history.export"), systemImage: "square.and.arrow.up")
                    }
                    Button(role: .destructive) {
                        isClearConfirmationPresented = true
                    } label: {
                        Label(text("voice.timing.history.clear"), systemImage: "trash")
                    }
                }
            }
        }
        .confirmationDialog(
            text("voice.timing.history.clear.confirm"),
            isPresented: $isClearConfirmationPresented,
            titleVisibility: .visible
        ) {
            Button(text("voice.timing.history.clear"), role: .destructive) {
                store.clear()
                traceStore.clear()
            }
        }
    }

    /// 一句话的一行：说的话（截图、图片写来源，没留下内容的不写），下面是耗时概要和时间。
    private func row(_ record: VoiceTurnTiming) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let trace = traceStore.record(id: record.id) {
                Text(trace.userText.isEmpty ? text("voice.trace.source.\(trace.source.rawValue)") : trace.userText)
                    .lineLimit(2)
            }
            Text(VoiceTimingBreakdown.summary(for: record, locale: locale))
                .font(.subheadline)
                .monospacedDigit()
            Text(record.recordedAt.formatted(date: .abbreviated, time: .standard))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// 汇总：句数与总耗时的中位数、P95。
    private func statistics(_ records: [VoiceTurnTiming]) -> String {
        guard let stats = VoiceTimingBreakdown.percentiles(records.map(\.totalMs)) else { return "" }
        return String(
            format: text("voice.timing.history.stats"),
            locale: locale,
            records.count,
            VoiceTimingBreakdown.format(stats.p50),
            VoiceTimingBreakdown.format(stats.p95)
        )
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
