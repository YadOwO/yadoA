import ActivityKit
import SwiftUI
import WidgetKit

/// 截图记账记好后的提示：有灵动岛的 iPhone 上在灵动岛里展开再收起，没有的从顶部落下一张纸色卡片。
///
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
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 10) {
                        ScreenshotResultCategoryIcon(
                            symbolName: state.symbolName,
                            foreground: .white,
                            background: .white.opacity(0.14)
                        )
                        ScreenshotResultTitle(state: state, subtitleStyle: .white.opacity(0.6))
                    }
                    .dynamicIsland(verticalPlacement: .belowIfTooWide)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(state.amount)
                        .font(.title2.weight(.semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .dynamicIsland(verticalPlacement: .belowIfTooWide)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ScreenshotResultFooter(state: state)
                        .foregroundStyle(.white.opacity(0.55))
                        .padding(.top, 6)
                }
            } compactLeading: {
                ScreenshotResultBadge(isDuplicate: state.isDuplicate)
            } compactTrailing: {
                Text(state.amount)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            } minimal: {
                ScreenshotResultBadge(isDuplicate: state.isDuplicate)
            }
            .widgetURL(WidgetLink.entry(state.transactionID).url)
            .keylineTint(ScreenshotResultBadge.islandPaper)
        }
    }
}

/// 没有灵动岛的 iPhone 顶部落下的卡片（也是锁屏上的样子）：纸色底、墨色字，排法和灵动岛展开时一样。
private struct ScreenshotResultBanner: View {
    let state: ScreenshotResultActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ScreenshotResultCategoryIcon(
                    symbolName: state.symbolName,
                    foreground: WidgetPalette.ink,
                    background: WidgetPalette.ink.opacity(0.08)
                )
                ScreenshotResultTitle(state: state, subtitleStyle: WidgetPalette.ink.opacity(0.6))
                Spacer(minLength: 8)
                Text(state.amount)
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    // 和小组件一样，锁着时金额由系统遮住
                    .privacySensitive()
            }
            ScreenshotResultFooter(state: state)
                .foregroundStyle(WidgetPalette.ink.opacity(0.55))
        }
        .foregroundStyle(WidgetPalette.ink)
        .padding(16)
    }
}

/// 分类图标：圆底上一个 SF Symbol。
private struct ScreenshotResultCategoryIcon: View {
    let symbolName: String
    let foreground: Color
    let background: Color

    var body: some View {
        Image(systemName: symbolName)
            .font(.system(size: 18, weight: .regular))
            .foregroundStyle(foreground)
            .frame(width: 40, height: 40)
            .background(background, in: Circle())
    }
}

/// 主行和副行：「星巴克」「微信 · 餐饮」。
private struct ScreenshotResultTitle: View {
    let state: ScreenshotResultActivityAttributes.ContentState
    let subtitleStyle: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(state.title)
                .font(.headline)
                .lineLimit(1)
            if !state.subtitle.isEmpty {
                Text(state.subtitle)
                    .font(.footnote)
                    .foregroundStyle(subtitleStyle)
                    .lineLimit(1)
            }
        }
    }
}

/// 底行：左边「✓ 已记 1 笔」或「这张截图记过了」，右边「点一下修改 / 查看」。
private struct ScreenshotResultFooter: View {
    let state: ScreenshotResultActivityAttributes.ContentState

    var body: some View {
        HStack(spacing: 8) {
            Label(state.status, systemImage: state.isDuplicate ? "doc.on.doc" : "checkmark")
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(state.action)
                .lineLimit(1)
        }
        .font(.caption)
    }
}

/// 收起时左边的小图标：记上了是对勾，记过了是两张纸。
private struct ScreenshotResultBadge: View {
    /// 灵动岛总是黑底，`WidgetPalette.paper` 深色时也是深色，这里固定用浅色模式的纸色（和 `PaperBackground` 一致）。
    static let islandPaper = Color(red: 0xF2 / 255, green: 0xEF / 255, blue: 0xE7 / 255)

    let isDuplicate: Bool

    var body: some View {
        Image(systemName: isDuplicate ? "doc.on.doc.fill" : "checkmark.circle.fill")
            .foregroundStyle(Self.islandPaper)
    }
}
