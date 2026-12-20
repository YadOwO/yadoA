import ActivityKit
import SwiftUI
import WidgetKit

/// 截图记账记好后的提示：有灵动岛的 iPhone 上在灵动岛里展开再收起，没有的从顶部落下一张纸色卡片。
///
/// 和记账页「刚记上的一笔」用同一个标记：红色随手涂的色块里写一笔账本红对勾，金额用衬线体。
/// App 在后台记好后开始、几秒后结束（`ScreenshotResultActivity`），文字都由 App 写好放在
/// `ScreenshotResultActivityAttributes.ContentState` 里。点一下打开 App，弹出这一笔的小票，下面的明细也滚到这一笔。
struct ScreenshotResultActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ScreenshotResultActivityAttributes.self) { context in
            ScreenshotResultBanner(state: context.state)
                .activityBackgroundTint(WidgetPalette.paper)
                .activitySystemActionForegroundColor(WidgetPalette.ink)
                .widgetURL(WidgetLink.entry(context.state.transactionID).url)
        } dynamicIsland: { context in
            let state = context.state
            let palette = ScreenshotResultPalette.island
            return DynamicIsland {
                // 摄像头两边：左边 App 名，右边「已记一笔」
                DynamicIslandExpandedRegion(.leading) {
                    Text(state.appName)
                        .font(.caption)
                        .foregroundStyle(palette.secondary)
                        .lineLimit(1)
                        .padding(.leading, 8)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(state.status)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(state.isDuplicate ? palette.secondary : palette.red)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.trailing, 8)
                }
                // 这一笔排成一行：标记、备注和「分类 · 账户」、金额；左右让开圆角
                DynamicIslandExpandedRegion(.bottom) {
                    ScreenshotResultEntryRow(state: state, palette: palette)
                        .padding(.horizontal, 8)
                        .padding(.top, 6)
                        .padding(.bottom, 4)
                }
            } compactLeading: {
                ScreenshotResultCompactMark(state: state)
            } compactTrailing: {
                Text(state.amount)
                    .font(.system(size: 15, weight: .semibold, design: .serif))
                    .monospacedDigit()
                    .foregroundStyle(palette.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            } minimal: {
                ScreenshotResultCompactMark(state: state)
            }
            .widgetURL(WidgetLink.entry(state.transactionID).url)
            .keylineTint(palette.red)
        }
    }
}

/// 两种底色上的配色。
private struct ScreenshotResultPalette {
    /// 主文字和金额。
    let primary: Color

    /// App 名、副行、「记过了」。
    let secondary: Color

    /// 账本红：对勾和「已记一笔」。
    let red: Color

    /// 对勾下面的色块。
    let markFill: Color

    /// 「记过了」时分类图标下面的色块。
    let neutralFill: Color

    /// 灵动岛：总是黑底，固定用深色模式的颜色，不跟系统外观（`WidgetPalette`、`LedgerRed` 浅色时是深墨、深红，在黑底上看不清）。
    static let island = ScreenshotResultPalette(
        primary: Color(red: 0xF2 / 255, green: 0xEF / 255, blue: 0xE7 / 255),
        secondary: .white.opacity(0.5),
        red: Color(red: 0xF0 / 255, green: 0x67 / 255, blue: 0x4C / 255),
        markFill: Color(red: 0xF0 / 255, green: 0x67 / 255, blue: 0x4C / 255).opacity(0.18),
        neutralFill: .white.opacity(0.12)
    )

    /// 没有灵动岛的 iPhone 顶部卡片、锁屏：纸色底、墨色字，跟系统外观。
    static let paper = ScreenshotResultPalette(
        primary: WidgetPalette.ink,
        secondary: WidgetPalette.ink.opacity(0.55),
        red: Color(.ledgerRed),
        markFill: Color(.ledgerRed).opacity(0.14),
        neutralFill: WidgetPalette.ink.opacity(0.08)
    )
}

/// 没有灵动岛的 iPhone 顶部落下的卡片（也是锁屏上的样子）：纸色底、手绘边框，排法和灵动岛展开时一样。
private struct ScreenshotResultBanner: View {
    let state: ScreenshotResultActivityAttributes.ContentState

    var body: some View {
        let palette = ScreenshotResultPalette.paper
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(state.appName)
                    .font(.caption)
                    .foregroundStyle(palette.secondary)
                Spacer(minLength: 8)
                Text(state.status)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(state.isDuplicate ? palette.secondary : palette.red)
            }
            .lineLimit(1)
            ScreenshotResultEntryRow(state: state, palette: palette)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .background {
            HandDrawnBox(cornerRadius: 20, seed: state.transactionID.handDrawnSeed)
                .stroke(palette.primary.opacity(0.5), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                .padding(6)
        }
    }
}

/// 这一笔：标记、备注和「分类 · 账户」、衬线体金额。
private struct ScreenshotResultEntryRow: View {
    let state: ScreenshotResultActivityAttributes.ContentState
    let palette: ScreenshotResultPalette

    var body: some View {
        HStack(spacing: 12) {
            ScreenshotResultMark(state: state, palette: palette)
            VStack(alignment: .leading, spacing: 2) {
                Text(state.title)
                    .font(.headline)
                    .foregroundStyle(palette.primary)
                if !state.subtitle.isEmpty {
                    Text(state.subtitle)
                        .font(.footnote)
                        .foregroundStyle(palette.secondary)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            Text(state.amount)
                .font(.system(size: 26, weight: .medium, design: .serif))
                .monospacedDigit()
                .foregroundStyle(palette.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .layoutPriority(1)
                // 和小组件一样，锁着时金额由系统遮住
                .privacySensitive()
        }
    }
}

/// 行首的标记：刚记上是红色色块里一笔对勾（和记账页刚记上的一笔一样），记过了是分类图标。
private struct ScreenshotResultMark: View {
    let state: ScreenshotResultActivityAttributes.ContentState
    let palette: ScreenshotResultPalette

    var body: some View {
        ZStack {
            HandDrawnBlob(seed: state.transactionID.handDrawnSeed)
                .fill(state.isDuplicate ? palette.neutralFill : palette.markFill)
            if state.isDuplicate {
                Image(systemName: state.symbolName)
                    .font(.system(size: 18))
                    .foregroundStyle(palette.primary)
            } else {
                HandDrawnTickShape()
                    .fill(palette.red)
                    .frame(width: 26, height: 26)
            }
        }
        .frame(width: 44, height: 44)
    }
}

/// 收起时左边的小标记：刚记上是红对勾，记过了是分类图标。
private struct ScreenshotResultCompactMark: View {
    let state: ScreenshotResultActivityAttributes.ContentState

    var body: some View {
        let palette = ScreenshotResultPalette.island
        if state.isDuplicate {
            Image(systemName: state.symbolName)
                .foregroundStyle(palette.primary)
        } else {
            HandDrawnTickShape()
                .fill(palette.red)
                .frame(width: 20, height: 20)
        }
    }
}
