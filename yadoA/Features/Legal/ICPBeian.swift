import SwiftUI

/// 中国大陆 App ICP 备案信息及展示规则。
///
/// 备案号只面向中国大陆地区展示（港澳台及海外不展示），点击后在 App 内打开工信部政务服务平台供查询核验。
nonisolated enum ICPBeian {
    /// 工信部核发的移动互联网应用程序备案编号。
    static let number = "湘ICP备2026061638号-1A"

    /// 工信部 ICP/IP 地址/域名信息备案管理系统官网。
    static let url = URL(string: "https://beian.miit.gov.cn")!

    /// 朗读备案号链接时的无障碍提示本地化键。
    static let hintLocalizationKey = "legal.icp.hint"

    /// 当前是否需要展示中国大陆 ICP 备案号。
    ///
    /// 与隐私政策同意规则保持一致：系统地区为中国大陆（`CN`，不含港澳台），
    /// 或已登录在广州服务器（`ServerRegion.mainland`）时展示；其他情况不展示。
    ///
    /// - Parameters:
    ///   - region: 手机所在地区，通常来自 `AppRegion.applying(to: .current, overrideCode:)`；取不到时为 nil。
    ///   - isSignedIn: 本机是否已登录账号。
    ///   - serverRegion: 本机记录的服务器地区。
    /// - Returns: 是否应展示 ICP 备案号。
    static func isShown(region: Locale.Region?, isSignedIn: Bool, serverRegion: ServerRegion) -> Bool {
        region == .chinaMainland || (isSignedIn && serverRegion == .mainland)
    }

    /// 结合手机真实地区与开发页模拟地区覆盖，判断是否需要展示 ICP 备案号。
    ///
    /// 不能从 SwiftUI 环境的 `locale` 取地区：App 内切换界面语言后，环境里的语言环境不带地区。
    ///
    /// - Parameters:
    ///   - regionOverride: 开发页存下的模拟地区原始值；正式包经 `AppRegion.effectiveOverride` 换算后恒不生效。
    ///   - isSignedIn: 本机是否已登录账号。
    ///   - storedServerRegion: 本机存下的服务器地区原始值。
    /// - Returns: 是否应展示 ICP 备案号。
    static func isShown(regionOverride: String?, isSignedIn: Bool, storedServerRegion: String?) -> Bool {
        let effectiveLocale = AppRegion.applying(
            to: .current,
            overrideCode: AppRegion.effectiveOverride(stored: regionOverride)
        )
        return isShown(
            region: effectiveLocale.region,
            isSignedIn: isSignedIn,
            serverRegion: ServerRegion.stored(rawValue: storedServerRegion)
        )
    }
}

/// 可点击跳转工信部备案查询页的 ICP 备案号链接，仅在中国大陆地区显示。
///
/// 点击后在 App 内用 `InAppSafariView` 打开工信部官网，与用户协议、隐私政策保持一致的浏览体验。
struct ICPBeianLink: View {
    @Environment(\.locale) private var locale

    /// 监听开发页模拟地区变化，切换地区后立即刷新显隐。
    @AppStorage(AppRegion.overrideStorageKey) private var regionOverride: String?
    /// 监听当前账号的服务器地区，切换账号或退出登录后立即刷新显隐。
    @AppStorage(ServerRegion.storageKey) private var storedServerRegion: String?

    /// 本机是否已登录账号。
    let isSignedIn: Bool
    /// 备案号文字样式，默认用脚注字号。
    var font: Font = .footnote
    /// UI 自动化和无障碍定位标识。
    let accessibilityIdentifier: String

    /// 是否正在 App 内展示工信部备案查询页。
    @State private var isSafariPresented = false

    var body: some View {
        if ICPBeian.isShown(
            regionOverride: regionOverride,
            isSignedIn: isSignedIn,
            storedServerRegion: storedServerRegion
        ) {
            Button {
                isSafariPresented = true
            } label: {
                Text(ICPBeian.number)
                    .font(font)
                    .foregroundStyle(.secondary)
                    .underline()
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isLink)
            .accessibilityHint(AccountLocalization.string(ICPBeian.hintLocalizationKey, locale: locale))
            .accessibilityIdentifier(accessibilityIdentifier)
            .sheet(isPresented: $isSafariPresented) {
                InAppSafariView(url: ICPBeian.url)
                    .ignoresSafeArea()
            }
        }
    }
}
