import SwiftUI

/// “我的”和各设置页共用的行高与间距；几处自己拼的行也从这里取，保持一样高。
enum ProfileSettingsLayout {
    /// 一行文字上下的留白。
    static let rowPadding: CGFloat = 14

    /// 带开关、时间选择的行上下的留白：控件本身比文字高，留白小一点，整行才和别的行一样高。
    static let controlRowPadding: CGFloat = 10

    /// 一行至少多高。
    static let minRowHeight: CGFloat = 52

    /// 分组之间的距离。
    static let sectionSpacing: CGFloat = 18

    /// 「我的」一级页面各框之间的距离：框少，留白多一点，页面更安静。
    static let rootSectionSpacing: CGFloat = 24
}

/// “我的”与“设置”共用的分组卡片：可选的分组标题加手绘边框卡片，支持浅色、深色及动态字号。
struct ProfileSettingsSection<Content: View>: View {
    @Environment(\.locale) private var locale

    /// 分组标题的本地化 key；为 `nil` 时只显示卡片。
    let titleKey: String?
    /// 手绘边框的随机种子，保证同一分组每次绘制一致。
    let seed: String
    /// 卡片内的行。
    @ViewBuilder let content: Content

    /// 创建分组卡片。
    ///
    /// - Parameters:
    ///   - titleKey: 分组标题的本地化 key；无标题时传 `nil`。
    ///   - seed: 手绘边框的种子；默认使用标题 key。无标题分组需传入各自不同的种子。
    ///   - content: 卡片内的行。
    init(_ titleKey: String?, seed: String? = nil, @ViewBuilder content: () -> Content) {
        self.titleKey = titleKey
        self.seed = seed ?? titleKey ?? ""
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let titleKey {
                Text(AccountLocalization.string(titleKey, locale: locale))
                    .font(.system(.subheadline, design: .serif, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 20)
                    .accessibilityAddTraits(.isHeader)
            }

            VStack(spacing: 0) { content }
                .ledgerFormBorder(seed: seed.handDrawnSeed)
        }
    }
}

/// 图标、标题、当前值与导航箭头组成的整行点击区域。
struct ProfileSettingsRow: View {
    @Environment(\.locale) private var locale

    /// 标题的本地化 key。
    let titleKey: String
    /// SF Symbols 图标名。
    let symbol: String
    /// 行尾显示的当前值；为空时只显示箭头。
    var value: String = ""
    /// 当前值的强调色；为 `nil` 时用灰色，表示“已开启”等生效状态时传入状态色。
    var valueTint: Color?
    /// 当前值文字变化时的过渡，例如余额用 `.numericText()` 滚动；为 `nil` 时用系统默认。
    var valueContentTransition: ContentTransition?
    /// 标题后面是否贴「会员」小标：会员功能对当前用户锁着时传 true。
    var showsMembershipBadge = false
    /// 自己画的图标，代替 `symbol`；图标本身就说明现状时用，例如同步的云。
    var icon: AnyView?

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Label {
                    Text(AccountLocalization.string(titleKey, locale: locale))
                } icon: {
                    if let icon {
                        icon
                    } else {
                        Image(systemName: symbol)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .labelStyle(ProfileSettingsLabelStyle())
                if showsMembershipBadge {
                    MembershipBadge()
                }
            }
            Spacer(minLength: 4)
            valueText
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .font(.body)
        .padding(.horizontal, 20)
        .padding(.vertical, ProfileSettingsLayout.rowPadding)
        .frame(minHeight: ProfileSettingsLayout.minRowHeight)
        .contentShape(Rectangle())
    }

    /// 行尾的当前值大约在一行里的哪儿，签到奖励飞到这里。
    ///
    /// - Parameter frame: 这一行的位置。
    /// - Returns: 几个字的值的中间，和 `frame` 同一个坐标空间。
    static func valueCenter(in frame: CGRect) -> CGPoint {
        CGPoint(x: frame.maxX - 62, y: frame.midY)
    }

    /// 行尾的当前值，按需套上内容过渡。
    @ViewBuilder
    private var valueText: some View {
        let text = Text(value)
            .foregroundStyle(valueTint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
            .multilineTextAlignment(.trailing)
        if let valueContentTransition {
            text.contentTransition(valueContentTransition)
        } else {
            text
        }
    }
}

/// 两行之间的手绘细线，从标题处开始。
struct ProfileSettingsRowDivider: View {
    var body: some View {
        HandDrawnRule(seed: 99)
            .stroke(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1, lineCap: .round))
            .frame(height: 3)
            .padding(.leading, 62)
            .padding(.trailing, 20)
            .accessibilityHidden(true)
    }
}

/// 统一个人页图标宽度，使用系统线性图标和主文字色。
struct ProfileSettingsLabelStyle: LabelStyle {
    /// 图标与标题的颜色；破坏性操作使用红色。
    var color: Color = .primary

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 14) {
            configuration.icon
                .font(.system(size: 21, weight: .regular))
                .frame(width: 28)
                .accessibilityHidden(true)
            configuration.title
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(color)
    }
}

/// 将按钮类行的留白纳入 Button 标签，使整行均可点击。
struct ProfileExportLabelStyle: LabelStyle {
    /// 图标与标题的颜色；破坏性操作使用红色。
    var color: Color = .primary

    func makeBody(configuration: Configuration) -> some View {
        Label(configuration)
            .labelStyle(ProfileSettingsLabelStyle(color: color))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, ProfileSettingsLayout.rowPadding)
            .frame(minHeight: ProfileSettingsLayout.minRowHeight)
            .contentShape(Rectangle())
    }
}

extension View {
    /// 带开关、时间选择的设置行：左右留白和别的行对齐，高度也一样。
    func profileControlRow() -> some View {
        padding(.horizontal, 20)
            .padding(.vertical, ProfileSettingsLayout.controlRowPadding)
            .frame(minHeight: ProfileSettingsLayout.minRowHeight)
    }

    /// 资料类弹层的胶囊输入框外观：浅灰底加细描边，浅色、深色外观都用系统语义色。
    func profileCapsuleField() -> some View {
        font(.title3)
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
            .background(Capsule().fill(Color(uiColor: .tertiarySystemFill)))
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
    }
}
