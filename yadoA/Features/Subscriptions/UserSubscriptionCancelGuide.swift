import SwiftUI

/// 「怎么退订」的内容：按扣费渠道给几步做法、一句提醒和一个按钮。
///
/// 步骤和提醒平时用 yado_ai 下发的（`UserSubscriptionCancelGuideCatalog`，在 yado_console 里改），这里写着的是 App 自带的一份，没取到时兜底。
/// 支付宝、微信的菜单路径 2026 年 12 月核对过（支付宝「我的 → 设置 → 支付设置 → 免密支付/自动扣款」，
/// 微信「我 → 服务 → 钱包 → 支付设置 → 自动续费」），这些菜单常随版本改，所以提醒里都留了一句找不到时怎么办。
/// Google Play 按 Google 帮助中心的说法（Play 商店头像 → 付款和订阅 → 订阅）。
struct UserSubscriptionCancelGuide: Equatable {
    /// 按钮做什么。
    enum Destination: Equatable {
        /// 打开 App Store 的订阅管理页。
        case appStore

        /// 打开一个网页，例如 Google Play 的订阅管理网页或服务的官网。
        case web(URL, titleKey: String, title: String?)

        /// 打开别的 App（支付宝、微信）；没装或打不开时什么都不做。
        case app(URL, titleKey: String)
    }

    /// 自带的几步做法的本地化键，按顺序。
    let stepKeys: [String]

    /// 自带的一句提醒的本地化键。
    let noteKey: String

    /// 按钮；没有合适的去处时为 `nil`。
    let link: Destination?

    /// 要显示的几步做法：有下发的用下发的，没有用自带的。
    ///
    /// - Parameters:
    ///   - served: 这个渠道下发的做法；从没取到过时为 `nil`。
    ///   - locale: 界面语言环境。
    func steps(served: ServedCancelGuide?, locale: Locale) -> [String] {
        served?.steps.map { $0.text(locale: locale) }
            ?? stepKeys.map { AccountLocalization.string($0, locale: locale) }
    }

    /// 要显示的提醒，取法和 `steps(served:locale:)` 一样。
    func note(served: ServedCancelGuide?, locale: Locale) -> String {
        served?.note.text(locale: locale) ?? AccountLocalization.string(noteKey, locale: locale)
    }

    /// Google Play 订阅管理网页：在 iPhone 上登录 Google 账号就能取消。
    static let googlePlayManagementURL = URL(string: "https://play.google.com/store/account/subscriptions")

    /// 打开支付宝的地址；只是打开 App，不跳到具体页面。
    static let alipayURL = URL(string: "alipay://")

    /// 打开微信的地址；只是打开 App，不跳到具体页面。
    static let wechatURL = URL(string: "weixin://")

    /// 某个扣费渠道的退订做法。
    ///
    /// - Parameters:
    ///   - channel: 扣费渠道。
    ///   - website: 查图标时知道的官网（如「cursor.com」）；只有官网信用卡用得上，不知道时为 `nil`。
    /// - Returns: 做法。
    static func guide(for channel: UserSubscriptionChannel, website: String?) -> UserSubscriptionCancelGuide {
        switch channel {
        case .appStore:
            UserSubscriptionCancelGuide(
                stepKeys: ["subscription.guide.app_store.step1", "subscription.guide.app_store.step2"],
                noteKey: "subscription.guide.app_store.note",
                link: .appStore
            )
        case .googlePlay:
            UserSubscriptionCancelGuide(
                stepKeys: ["subscription.guide.google_play.step1", "subscription.guide.google_play.step2"],
                noteKey: "subscription.guide.google_play.note",
                link: googlePlayManagementURL.map { .web($0, titleKey: "subscription.guide.google_play.open", title: nil) }
            )
        case .alipay:
            UserSubscriptionCancelGuide(
                stepKeys: [
                    "subscription.guide.alipay.step1",
                    "subscription.guide.alipay.step2",
                    "subscription.guide.alipay.step3",
                ],
                noteKey: "subscription.guide.alipay.note",
                link: alipayURL.map { .app($0, titleKey: "subscription.guide.alipay.open") }
            )
        case .wechat:
            UserSubscriptionCancelGuide(
                stepKeys: [
                    "subscription.guide.wechat.step1",
                    "subscription.guide.wechat.step2",
                    "subscription.guide.wechat.step3",
                ],
                noteKey: "subscription.guide.wechat.note",
                link: wechatURL.map { .app($0, titleKey: "subscription.guide.wechat.open") }
            )
        case .card:
            UserSubscriptionCancelGuide(
                stepKeys: ["subscription.guide.card.step1", "subscription.guide.card.step2"],
                noteKey: "subscription.guide.card.note",
                link: websiteURL(website).map { .web($0, titleKey: "subscription.guide.card.open", title: website) }
            )
        case .other:
            UserSubscriptionCancelGuide(
                stepKeys: ["subscription.guide.other.step1", "subscription.guide.other.step2"],
                noteKey: "subscription.guide.other.note",
                link: nil
            )
        }
    }

    /// 官网的地址：查图标时记下的是不带协议的「cursor.com」「aliyun.com/product/ecs」，补上 https。
    ///
    /// - Parameter website: 官网；为空时为 `nil`。
    /// - Returns: 可以打开的网址；写法不对时为 `nil`。
    static func websiteURL(_ website: String?) -> URL? {
        guard let website = website?.trimmingCharacters(in: .whitespacesAndNewlines), !website.isEmpty else { return nil }
        let text = website.contains("://") ? website : "https://\(website)"
        guard let url = URL(string: text), url.scheme == "https" || url.scheme == "http", url.host() != nil else { return nil }
        return url
    }
}

/// 详情页里收着的「怎么退订」：标题一行写扣费渠道，点开是几步做法、一句提醒、一个按钮，最后提醒退订好了回来点「我已取消」。
///
/// 默认收起；从试用提醒的「去取消」点进来时一打开就展开。
struct UserSubscriptionCancelGuideView: View {
    @Environment(\.locale) private var locale
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 扣费渠道。
    let channel: UserSubscriptionChannel

    /// 退订做法。
    let guide: UserSubscriptionCancelGuide

    /// 是否展开。
    @Binding var isExpanded: Bool

    /// 退订好了以后能不能点「我已取消」：订阅中、试用中的才提这一句。
    let suggestsMarkingCancelled: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeOut(duration: 0.2)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Text(text("subscription.guide.title"))
                        .font(.body.weight(.medium))
                        .foregroundStyle(Color.primary)
                    Spacer(minLength: 8)
                    Text(text(channel.titleKey))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(text(isExpanded ? "subscription.guide.expanded" : "subscription.guide.collapsed"))
            .accessibilityHint(text("subscription.guide.hint"))
            .accessibilityIdentifier("subscription-detail-cancel-guide")

            if isExpanded {
                content
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 16)
        .ledgerFormBorder(seed: 77)
    }

    /// 展开后的做法、提醒和按钮。
    private var content: some View {
        let served = UserSubscriptionCancelGuideCatalog.shared.guide(for: channel)
        return VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(guide.steps(served: served, locale: locale).enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(index + 1, format: .number)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .frame(width: 22, height: 22)
                        .background {
                            HandDrawnBlob(seed: UInt64(90 + index))
                                .fill(Color.accentColor.opacity(0.1))
                        }
                        .accessibilityHidden(true)
                    Text(step)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }

            Text(guide.note(served: served, locale: locale))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let link = guide.link {
                linkButton(link)
            }

            if suggestsMarkingCancelled {
                Text(text("subscription.guide.done_hint"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.bottom, 14)
    }

    /// 打开订阅管理页、网页或 App 的按钮：手绘框，按下缩一点。
    @ViewBuilder
    private func linkButton(_ link: UserSubscriptionCancelGuide.Destination) -> some View {
        switch link {
        case .appStore:
            if let url = UserSubscriptionChannel.appStoreManagementURL {
                guideButton(title: text("subscription.edit.manage_app_store"), systemImage: "arrow.up.forward.app") {
                    openURL(url)
                }
                .accessibilityIdentifier("subscription-detail-guide-app-store")
            }
        case let .web(url, titleKey, title):
            let label = title.map { AccountLocalization.formatted(titleKey, value: $0, locale: locale) } ?? text(titleKey)
            guideButton(title: label, systemImage: "safari") {
                openURL(url)
            }
            .accessibilityIdentifier("subscription-detail-guide-web")
        case let .app(url, titleKey):
            guideButton(title: text(titleKey), systemImage: "arrow.up.forward.app") {
                // 不先问能不能打开：没装就什么都不发生，不弹提示
                openURL(url) { _ in }
            }
            .accessibilityIdentifier("subscription-detail-guide-app")
        }
    }

    /// 一个整行宽的手绘框按钮。
    private func guideButton(title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.primary)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(UserSubscriptionOutlineButtonStyle(seed: 88, cornerRadius: 14))
    }

    /// 按当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 详情页里的次要按钮：手绘框、墨色字，按下缩到 0.97，不震（FEEL：次要按钮）。
struct UserSubscriptionOutlineButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    /// 笔迹种子。
    var seed: UInt64 = 151

    /// 圆角。
    var cornerRadius: CGFloat = 18

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 12)
            .background {
                HandDrawnBox(cornerRadius: cornerRadius, seed: seed)
                    .stroke(
                        Color.primary.opacity(isEnabled ? 0.5 : 0.2),
                        style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round)
                    )
            }
            .opacity(isEnabled ? 1 : 0.4)
            .scaleEffect(configuration.isPressed && isEnabled ? 0.97 : 1)
            .animation(.spring(duration: 0.25, bounce: 0.4), value: configuration.isPressed)
            .contentShape(Rectangle())
    }
}
