import SwiftUI

/// 墨色实底的胶囊主按钮：资料、账号类弹层和预算页共用；深色外观下自动反色，进行中在原位转圈、宽度不变。
///
/// - 底色和文字用 `accentColor` / `onAccent` 这一对固定颜色，不用 `Color.primary` 和 `systemBackground`：
///   弹层是玻璃底时，系统会把 `Color.primary` 的实底压暗，按钮就看不清了。
/// - 不可点时换成浅灰底、灰字，不靠整体变淡：`.plain` 样式会自己再淡一次，叠起来字就看不见了。
struct InkCapsuleButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    /// 是否正在进行，显示转圈；这时按钮通常不可点，但保持实底，看得出是在处理。
    var isLoading = false

    /// 是否为注销账号这类不可撤销的操作：红底白字。
    var isDestructive = false

    /// 是否横向占满一行。
    var isFullWidth = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isLoading ? 0 : 1)
            .overlay {
                if isLoading {
                    ProgressView()
                        .tint(activeForeground)
                }
            }
            .font(.body.weight(.semibold))
            .foregroundStyle(isActive ? activeForeground : Color(uiColor: .secondaryLabel))
            .padding(.horizontal, 36)
            .frame(maxWidth: isFullWidth ? .infinity : nil, minHeight: 52)
            .background(Capsule().fill(isActive ? activeFill : Color(uiColor: .tertiarySystemFill)))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(Capsule())
    }

    /// 是否画成实底：可以点，或正在进行。
    private var isActive: Bool { isEnabled || isLoading }

    /// 实底的颜色。
    private var activeFill: Color { isDestructive ? .red : .accentColor }

    /// 实底上文字和转圈的颜色。
    private var activeForeground: Color { isDestructive ? .white : Color(.onAccent) }
}

#Preview {
    VStack(spacing: 16) {
        Button("保存个人资料") {}
            .buttonStyle(InkCapsuleButtonStyle())
        Button("保存个人资料") {}
            .buttonStyle(InkCapsuleButtonStyle())
            .disabled(true)
        Button("保存个人资料") {}
            .buttonStyle(InkCapsuleButtonStyle(isLoading: true))
            .disabled(true)
        Button("注销") {}
            .buttonStyle(InkCapsuleButtonStyle(isDestructive: true))
        Button("就定这个数") {}
            .buttonStyle(InkCapsuleButtonStyle(isFullWidth: true))
    }
    .padding(24)
}
