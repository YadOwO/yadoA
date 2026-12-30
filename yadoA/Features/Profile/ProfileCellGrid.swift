import SwiftUI

/// 「我的」页的田字格：一个手绘框里两格一排，中间一道手绘竖线。
///
/// 里面依次放 `ProfileCellPair`，两排之间放 `ProfileCellRowRule`。字号调到辅助功能那几档时一格占一整行，不画竖线。
struct ProfileCellGrid<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// 手绘边框和竖线的笔迹种子。
    let seed: String

    /// 框里的几排。
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .overlay {
                if !dynamicTypeSize.isAccessibilitySize {
                    HandDrawnRule(seed: "\(seed).divider".handDrawnSeed, axis: .vertical)
                        .stroke(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                        .frame(width: 3)
                        .padding(.vertical, 12)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .ledgerFormBorder(seed: seed.handDrawnSeed)
    }
}

/// 田字格里的一排：左右两格一样宽、一样高。
struct ProfileCellPair<Leading: View, Trailing: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// 左边一格。
    private let leading: Leading

    /// 右边一格。
    private let trailing: Trailing

    /// - Parameters:
    ///   - leading: 左边一格。
    ///   - trailing: 右边一格。
    init(@ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
        self.leading = leading()
        self.trailing = trailing()
    }

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 0) {
                leading
                ProfileSettingsRowDivider()
                trailing
            }
        } else {
            HStack(spacing: 0) {
                leading
                trailing
            }
        }
    }
}

/// 田字格两排之间的手绘横线。
struct ProfileCellRowRule: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            ProfileSettingsRowDivider()
        } else {
            HandDrawnRule(seed: 77)
                .stroke(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                .frame(height: 3)
                .padding(.horizontal, 18)
                .accessibilityHidden(true)
        }
    }
}

/// 田字格里的一格：左边图标，右边上面标题、下面一行小字写现状。
struct ProfileCell: View {
    @Environment(\.locale) private var locale

    /// 标题的本地化 key。
    let titleKey: String

    /// SF Symbols 图标名。
    let symbol: String

    /// 标题下面的小字；为空时照样占一行，内容取到以后标题不会跳。
    let value: String

    /// 小字的强调色；为 `nil` 时用灰色。
    var valueTint: Color?

    /// 小字变化时的过渡，例如余额用 `.numericText()` 滚动；为 `nil` 时用系统默认。
    var valueContentTransition: ContentTransition?

    /// 图标离格子左边多远。
    private static let leadingPadding: CGFloat = 18

    /// 图标那一列的宽度。
    private static let iconWidth: CGFloat = 26

    /// 图标和文字的间距。
    private static let iconSpacing: CGFloat = 12

    var body: some View {
        HStack(spacing: Self.iconSpacing) {
            Image(systemName: symbol)
                .font(.system(size: 21, weight: .regular))
                .frame(width: Self.iconWidth)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                // iPad 左栏里一格只有 140pt 左右，英文长一点的标题缩小一点放下
                Text(AccountLocalization.string(titleKey, locale: locale))
                    .font(.body)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                valueText
            }

            Spacer(minLength: 0)
        }
        .foregroundStyle(.primary)
        .padding(.leading, Self.leadingPadding)
        .padding(.trailing, 8)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// 标题下面的小字，按需套上内容过渡。
    @ViewBuilder
    private var valueText: some View {
        // 空串不占高度，换成一个空格
        let text = Text(value.isEmpty ? " " : value)
            .font(.system(.footnote, design: .serif))
            .foregroundStyle(valueTint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
        if let valueContentTransition {
            text.contentTransition(valueContentTransition)
        } else {
            text
        }
    }

    /// 小字大约在一格里的哪儿，签到奖励飞到这里。
    ///
    /// - Parameter frame: 这一格的位置。
    /// - Returns: 小字开头几个字的中间，和 `frame` 同一个坐标空间。
    static func valueCenter(in frame: CGRect) -> CGPoint {
        let textLeading: CGFloat = leadingPadding + iconWidth + iconSpacing
        return CGPoint(x: frame.minX + textLeading + 20, y: frame.midY + 11)
    }
}
