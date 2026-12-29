#if DEBUG
import SwiftUI

/// 「我的 → 页面最下面 → 开发」：开发调试的总入口。
///
/// 这一页只放最常用的（AI 过程、会员开关）和各组入口，具体的开关、按钮在下一层，各组见同目录的几个页面。
/// 哪一组里有开着的开关或手动指定，入口右边写「改了 N 项」，免得测完忘了改回来。
///
/// 只在 DEBUG 包存在，入口由 `DeveloperTools.isEnabled` 控制。数值是给开发者看的原始值，不做本地化。
struct DeveloperView: View {
    @Environment(\.locale) private var locale
    /// 当前账号的 AI 点数与签到状态；预览中没有注入时为 nil，此时不显示签到和礼包。
    @Environment(AIPointsStore.self) private var aiPoints: AIPointsStore?
    /// 会员状态；预览中没有注入时为 nil，此时不显示会员测试。
    @Environment(MembershipStore.self) private var membership: MembershipStore?

    // 下面几个只用来数「改了 N 项」，在各自的页面里改

    @AppStorage(LedgerGiftDebug.fullMonthKey) private var treatsLedgerMonthAsFull = false
    @AppStorage(BeanJarEditionDebug.storageKey) private var treatsMonthAsNewYearJar = false
    @AppStorage(AppRegion.overrideStorageKey) private var regionOverride: String?
    @AppStorage(ServerRegion.debugOverrideStorageKey) private var serverRegionOverride: String?
    @AppStorage(ChristmasSeason.debugOverrideStorageKey) private var christmasOverride: String?
    @AppStorage(LocalDataFailureSimulation.storageKey) private var simulatesLocalDataFailure = false

    /// 是否连 dev：重置签到、改账本币种这类只在 dev 能用。
    private let isDev = AppEnvironment.current == .dev

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    VoiceTimingHistoryView()
                } label: {
                    LabeledContent(
                        text("voice.timing.history.title"),
                        value: VoiceTimingStore.shared.records.count.formatted()
                    )
                }
                .accessibilityIdentifier("developer-voice-timing")
            }

            if let membership {
                membershipSection(membership)
            }

            Section(text("developer.section.tests")) {
                // 服务端只有 dev 环境开放重置接口，DebugProd 连的是线上
                if isDev, let aiPoints {
                    pageLink(
                        "developer.page.rewards",
                        systemImage: "gift",
                        changes: [treatsLedgerMonthAsFull, treatsMonthAsNewYearJar]
                    ) {
                        DeveloperRewardsView(aiPoints: aiPoints)
                    }
                }
                pageLink("developer.page.guides", systemImage: "text.bubble") {
                    DeveloperGuidesView()
                }
                pageLink("developer.page.ai", systemImage: "sparkles") {
                    DeveloperAIView()
                }
                pageLink(
                    "developer.page.region",
                    systemImage: "globe",
                    changes: [isDev && AppRegion.normalizedCode(regionOverride) != nil, serverRegionOverride != nil]
                ) {
                    DeveloperRegionView()
                }
                pageLink("developer.page.appearance", systemImage: "paintbrush", changes: [christmasOverride != nil]) {
                    DeveloperAppearanceView()
                }
            }

            Section(text("developer.section.info")) {
                pageLink(
                    "developer.page.data",
                    systemImage: "arrow.triangle.2.circlepath",
                    changes: [simulatesLocalDataFailure]
                ) {
                    DeveloperDataView()
                }
                DeveloperInfoRow(titleKey: "developer.app.version", value: AppVersion.string())
                DeveloperInfoRow(titleKey: "developer.app.environment", value: AppEnvironment.current.rawValue)
                DeveloperInfoRow(titleKey: "developer.app.bundleID", value: Bundle.main.bundleIdentifier ?? "—")
            }
        }
        .developerPage("developer.title")
    }

    /// 进下一层的一行；这一组里有改过的，右边写「改了 N 项」。
    ///
    /// - Parameters:
    ///   - titleKey: 标题的本地化键，和那一页的标题是同一条。
    ///   - systemImage: 图标。
    ///   - changes: 这一组里每个开关、手动指定现在是不是改过。
    ///   - destination: 那一页。
    private func pageLink(
        _ titleKey: String,
        systemImage: String,
        changes: [Bool] = [],
        @ViewBuilder destination: () -> some View
    ) -> some View {
        let changedCount = changes.filter(\.self).count
        return NavigationLink(destination: destination()) {
            LabeledContent {
                if changedCount > 0 {
                    Text(AccountLocalization.formatted(
                        "developer.changed", value: changedCount.formatted(.number.locale(locale)), locale: locale
                    ))
                }
            } label: {
                Label(text(titleKey), systemImage: systemImage)
            }
        }
        .accessibilityIdentifier(titleKey.replacingOccurrences(of: ".", with: "-"))
    }

    /// 会员测试：不用真的买，切换跟随账号、当作会员、当作非会员；下面一行是账号真实的会员状态。
    ///
    /// 只改本机判断，所有调试包都有（DebugProd 也不会动线上数据）。
    ///
    /// - Parameter membership: 会员状态。
    private func membershipSection(_ membership: MembershipStore) -> some View {
        Section {
            Picker(
                text("developer.membership.override"),
                selection: Binding(
                    get: { membership.debugOverride },
                    set: { membership.setDebugOverride($0) }
                )
            ) {
                Text(text("developer.membership.followAccount")).tag(MembershipStore.DebugOverride?.none)
                Text(text("developer.membership.member")).tag(MembershipStore.DebugOverride?.some(.member))
                Text(text("developer.membership.notMember")).tag(MembershipStore.DebugOverride?.some(.notMember))
            }
            .accessibilityIdentifier("developer-membership-override")

            DeveloperInfoRow(titleKey: "developer.membership.accountState", value: membershipStateDescription(membership))
        } header: {
            Text(text("developer.section.membership"))
        } footer: {
            Text(text("developer.membership.footer"))
        }
    }

    /// 账号真实会员状态的原始描述，不受手动指定影响，例如 `member, expires: …, sandbox: true`。
    ///
    /// - Parameter membership: 会员状态。
    private func membershipStateDescription(_ membership: MembershipStore) -> String {
        switch membership.state {
        case let .member(info):
            "member, expires: \(info.expiresAt.map { DeveloperInfoRow.formatted($0, locale: locale) } ?? "—"), sandbox: \(info.isSandbox), points: \(info.pointsRecipient)"
        case .notMember:
            "notMember"
        }
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 一行只读信息；值用等宽字体，长按可复制。
struct DeveloperInfoRow: View {
    @Environment(\.locale) private var locale

    /// 标题的本地化键。
    let titleKey: String

    /// 原始值。
    let value: String

    var body: some View {
        LabeledContent(AccountLocalization.string(titleKey, locale: locale)) {
            Text(value)
                .font(.footnote.monospaced())
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }

    /// 按应用当前语言写日期时间，精确到秒。
    static func formatted(_ date: Date, locale: Locale) -> String {
        date.formatted(Date.FormatStyle(date: .numeric, time: .standard, locale: locale))
    }
}

/// 「开发」各页共用的标题和纸面底色。
private struct DeveloperPageModifier: ViewModifier {
    @Environment(\.locale) private var locale

    /// 标题的本地化键。
    let titleKey: String

    func body(content: Content) -> some View {
        content
            .navigationTitle(AccountLocalization.string(titleKey, locale: locale))
            .navigationBarTitleDisplayMode(.inline)
            .paperPage()
    }
}

extension View {
    /// 「开发」里的一页：标题居中，纸面底色。
    ///
    /// - Parameter titleKey: 标题的本地化键。
    func developerPage(_ titleKey: String) -> some View {
        modifier(DeveloperPageModifier(titleKey: titleKey))
    }
}
#endif
