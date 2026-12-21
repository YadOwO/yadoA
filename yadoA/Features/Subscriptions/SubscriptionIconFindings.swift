import SwiftUI

// 「刚找到的图标」：按订阅名新查到图标后，订阅页顶部说一声（`SubscriptionIconFindingRow`），
// 点开是清单（`SubscriptionIconFindingsView`），每个图标写明从哪来，认错的点「不对」换回分类图标，
// 还可以顺手去意见反馈，输入框里已经写好是哪个订阅、现在用的是哪个图标。
// 长按菜单里的「图标不对」点完也问一句要不要去意见反馈（`subscriptionWrongIconFollowUp`）。

// MARK: - 来源与草稿

/// 订阅图标从哪来：App Store 上的某个 App，或某个官网。
nonisolated struct SubscriptionIconSource: Equatable, Sendable {
    /// 服务的官方名；图标来自 App Store 时就是 App 名。
    let appName: String?

    /// 图标取自官网时的官网（如「cursor.com」「aliyun.com/product/ecs」）。
    let website: String?

    /// 两项都没有时为 `nil`。
    init?(appName: String?, website: String?) {
        let trimmedName = appName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedWebsite = website?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.appName = trimmedName?.isEmpty == false ? trimmedName : nil
        self.website = trimmedWebsite?.isEmpty == false ? trimmedWebsite : nil
        guard self.appName != nil || self.website != nil else { return nil }
    }

    /// 官网只写域名（「aliyun.com/product/ecs」写成「aliyun.com」），读起来短一些。
    var websiteHost: String? {
        website.flatMap { $0.split(separator: "/").first.map(String.init) }
    }

    /// 清单里图标下面那一行：「官网 cursor.com」「App Store 上的「哔哩哔哩」」。
    ///
    /// - Parameter locale: 文案使用的语言环境。
    /// - Returns: 说明文字。
    @MainActor
    func text(locale: Locale) -> String {
        if let host = websiteHost {
            return AccountLocalization.formatted("subscription.icon.source.website", value: host, locale: locale)
        }
        return AccountLocalization.formatted("subscription.icon.source.app", value: appName ?? "", locale: locale)
    }
}

/// 「图标不对」带去意见反馈的草稿：只说哪个订阅的图标不对、现在用的是哪个，不要用户写对的是什么（团队在管理端自己找）。
enum SubscriptionIconFeedbackDraft {
    /// 写草稿。
    ///
    /// - Parameters:
    ///   - name: 订阅名。
    ///   - source: 现在（或刚说不对的）图标从哪来；不知道时为 `nil`。
    ///   - locale: 文案使用的语言环境。
    /// - Returns: 草稿正文。
    static func text(name: String, source: SubscriptionIconSource?, locale: Locale) -> String {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let host = source?.websiteHost {
            return String(
                format: AccountLocalization.string("subscription.icon.feedback.draft.website", locale: locale),
                locale: locale,
                trimmedName,
                host
            )
        }
        if let appName = source?.appName {
            return String(
                format: AccountLocalization.string("subscription.icon.feedback.draft.app", locale: locale),
                locale: locale,
                trimmedName,
                appName
            )
        }
        return AccountLocalization.formatted("subscription.icon.feedback.draft.plain", value: trimmedName, locale: locale)
    }
}

/// 打开意见反馈时带上的草稿；用作弹层的 item 和导航的值。
struct SubscriptionIconFeedbackRequest: Identifiable, Hashable {
    /// 每次打开一个新的。
    let id = UUID()

    /// 输入框里预先写好的文字。
    let draft: String
}

// MARK: - 长按「图标不对」之后

/// 长按菜单里点了「图标不对」之后，由订阅页接着问一句要不要去意见反馈。
struct SubscriptionWrongIconFollowUpAction {
    /// 订阅页的处理：参数是订阅名和那个图标从哪来。
    fileprivate let handler: (String, SubscriptionIconSource?) -> Void

    /// 刚说了不对。
    ///
    /// - Parameters:
    ///   - name: 订阅名。
    ///   - source: 那个图标从哪来；不知道时为 `nil`。
    func callAsFunction(name: String, source: SubscriptionIconSource?) {
        handler(name, source)
    }
}

/// `SubscriptionWrongIconFollowUpAction` 的环境键。
private nonisolated struct SubscriptionWrongIconFollowUpKey: EnvironmentKey {
    static var defaultValue: SubscriptionWrongIconFollowUpAction? { nil }
}

extension EnvironmentValues {
    /// 长按「图标不对」之后的追问；只在订阅页里有值，别处（预览、编辑页）点完就结束，和以前一样。
    nonisolated var subscriptionWrongIconFollowUp: SubscriptionWrongIconFollowUpAction? {
        get { self[SubscriptionWrongIconFollowUpKey.self] }
        set { self[SubscriptionWrongIconFollowUpKey.self] = newValue }
    }
}

/// 订阅页上「图标不对」之后的追问：已换回分类图标，要不要也去意见反馈说一声。
private struct SubscriptionWrongIconFollowUpModifier: ViewModifier {
    @Environment(\.locale) private var locale

    /// 刚说不对的订阅和图标来源；为 `nil` 时不问。
    @State private var pending: Pending?

    /// 要打开的意见反馈。
    @State private var feedback: SubscriptionIconFeedbackRequest?

    /// 刚说不对的那个订阅。
    private struct Pending {
        let name: String
        let source: SubscriptionIconSource?
    }

    func body(content: Content) -> some View {
        content
            .environment(\.subscriptionWrongIconFollowUp, SubscriptionWrongIconFollowUpAction { name, source in
                pending = Pending(name: name, source: source)
            })
            .confirmationDialog(
                text("subscription.icon.wrong.followup.title"),
                isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                titleVisibility: .visible,
                presenting: pending
            ) { item in
                Button(text("subscription.icon.wrong.followup.feedback")) {
                    feedback = SubscriptionIconFeedbackRequest(
                        draft: SubscriptionIconFeedbackDraft.text(name: item.name, source: item.source, locale: locale)
                    )
                }
                .accessibilityIdentifier("subscription-wrong-icon-feedback")
                Button(text("subscription.icon.wrong.followup.skip"), role: .cancel) {}
            } message: { _ in
                Text(text("subscription.icon.wrong.followup.message"))
            }
            .sheet(item: $feedback) { request in
                SubscriptionIconFeedbackSheet(draft: request.draft)
            }
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

extension View {
    /// 订阅页接住长按菜单里的「图标不对」：点完问一句要不要去意见反馈，草稿已经写好。
    func subscriptionWrongIconFollowUp() -> some View {
        modifier(SubscriptionWrongIconFollowUpModifier())
    }
}

/// 从订阅页单独打开的意见反馈：带关闭按钮，输入框里已经写好草稿。
struct SubscriptionIconFeedbackSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    /// 未登录时点「登录」用：先关掉本弹层，以及外层的语音订阅弹层或聊天页，再打开登录页，登录页在它们之下。
    @Environment(SignInPresentation.self) private var signInPresentation
    /// 语音状态：订阅页从语音卡片弹层或聊天页进入时，点「登录」要把外层一并关掉，否则根视图上的登录页被挡住；从 Tab 进入时可能没有注入，所以是可选的。
    @Environment(VoiceBookkeepingState.self) private var voice: VoiceBookkeepingState?

    /// 草稿。
    let draft: String

    var body: some View {
        NavigationStack {
            FeedbackView(initialDraft: draft, onSignIn: {
                dismiss()
                voice?.isSubscriptionsPresented = false
                voice?.isChatPresented = false
                signInPresentation.present(reason: .feedback)
            })
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(AccountLocalization.string("common.close", locale: locale), systemImage: "xmark") {
                            dismiss()
                        }
                    }
                }
        }
    }
}

// MARK: - 订阅页顶部那一行

/// 「刚找到的图标」里的一个订阅：清单和顶部那一行都用。
struct SubscriptionIconFinding: Identifiable, Equatable {
    /// 本机记录的键。
    let key: String

    /// 订阅名。
    let name: String

    /// 图标地址，已按当前 AI 服务地址补全。
    let iconURL: URL

    /// 没有图标时显示的分类图标（SF Symbol 名）。
    let symbolName: String

    /// 图标从哪来；不知道时为 `nil`。
    let source: SubscriptionIconSource?

    var id: String { key }

    /// 把要提的「刚找到」配上订阅页里的分类图标；订阅已经不在列表里的不要。
    ///
    /// - Parameters:
    ///   - finds: `SubscriptionIconStore.findsToAnnounce` 的结果。
    ///   - rows: 订阅页的行，用来取分类图标。
    ///   - store: 图标仓库；为空时用 App 共用的那一个。
    ///   - region: 地区代码。
    /// - Returns: 清单项，顺序同 `finds`。
    @MainActor
    static func make(
        finds: [SubscriptionIconStore.RecentFind],
        rows: [UserSubscriptionRowPresentation],
        store: SubscriptionIconStore? = nil,
        region: String = SubscriptionIconStore.currentRegion
    ) -> [SubscriptionIconFinding] {
        let store = store ?? .shared
        var symbols: [String: String] = [:]
        for row in rows {
            let key = SubscriptionIconStore.cacheKey(name: row.title, region: region)
            if symbols[key] == nil {
                symbols[key] = row.symbolName
            }
        }
        return finds.compactMap { find in
            guard let symbolName = symbols[find.key] else { return nil }
            return SubscriptionIconFinding(
                key: find.key,
                name: find.name,
                iconURL: SubscriptionIconStore.resolvedIconURL(find.iconURL),
                symbolName: symbolName,
                source: store.iconSource(forName: find.name, region: region)
            )
        }
    }
}

/// 订阅页顶部的一行：「为你找到了 Cursor、腾讯视频 的图标」，左边叠着刚找到的图标，点开看清单。
///
/// 和「账本里有几笔像订阅」同一个样子；两条都有时这条在下面。
struct SubscriptionIconFindingRow: View {
    @Environment(\.locale) private var locale

    /// 刚找到的图标，至少一个。
    let findings: [SubscriptionIconFinding]

    /// 点开清单。
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                stackedIcons
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(AccountLocalization.string("subscription.icon.finding.detail", locale: locale))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .ledgerFormBorder(seed: 713)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("subscription-icon-finding")
    }

    /// 最多叠两个图标：第二个往右下错开，压在第一个上面。
    private var stackedIcons: some View {
        let shown = Array(findings.prefix(2))
        return ZStack(alignment: .topLeading) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, finding in
                SubscriptionServiceIcon(iconURL: finding.iconURL, size: 26) {
                    Image(systemName: finding.symbolName)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 26, height: 26)
                        .background(Color.accentColor.opacity(0.08), in: HandDrawnBlob(seed: finding.key.handDrawnSeed))
                }
                // 一圈纸色描边，把两个图标分开
                .padding(1.5)
                .background(Color(.paperBackground), in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                .offset(x: CGFloat(index) * 12, y: CGFloat(index) * 8)
            }
        }
        // 两个时错开后约 41×37，一个时放在 36 见方的正中，和「账本里找」那行的图标位置对齐
        .frame(width: shown.count > 1 ? 42 : 36, height: shown.count > 1 ? 38 : 36, alignment: shown.count > 1 ? .topLeading : .center)
    }

    /// 「为你找到了 A 的图标」「为你找到了 A、B 的图标」「为你找到了 A、B 等 5 个订阅的图标」。
    private var title: String {
        let names = findings.map(\.name)
        switch names.count {
        case 1:
            return AccountLocalization.formatted("subscription.icon.finding.title.one", value: names[0], locale: locale)
        case 2:
            return String(
                format: AccountLocalization.string("subscription.icon.finding.title.two", locale: locale),
                locale: locale,
                names[0],
                names[1]
            )
        default:
            return String(
                format: AccountLocalization.string("subscription.icon.finding.title.many", locale: locale),
                locale: locale,
                names[0],
                names[1],
                names.count
            )
        }
    }
}

// MARK: - 清单

/// 一次打开的「刚找到的图标」清单：记着点了「不对」的，关上清单时统一告诉服务端，中途可以撤销。
@Observable
final class SubscriptionIconFindingsSession {
    /// 打开时的清单。
    let findings: [SubscriptionIconFinding]

    /// 点了「不对」的，按记录键存撤销凭据。
    private(set) var rejections: [String: SubscriptionIconStore.Rejection] = [:]

    /// 图标仓库。
    @ObservationIgnored private let store: SubscriptionIconStore

    /// 地区代码。
    @ObservationIgnored private let region: String

    /// 创建一次清单。
    ///
    /// - Parameters:
    ///   - findings: 清单项。
    ///   - store: 图标仓库。
    ///   - region: 地区代码。
    init(
        findings: [SubscriptionIconFinding],
        store: SubscriptionIconStore = .shared,
        region: String = SubscriptionIconStore.currentRegion
    ) {
        self.findings = findings
        self.store = store
        self.region = region
    }

    /// 这一项是否已经说了不对。
    func isRejected(_ finding: SubscriptionIconFinding) -> Bool {
        rejections[finding.key] != nil
    }

    /// 说不对：本机马上换回分类图标。
    func reject(_ finding: SubscriptionIconFinding) {
        guard rejections[finding.key] == nil, let rejection = store.rejectIcon(name: finding.name, region: region) else { return }
        rejections[finding.key] = rejection
    }

    /// 撤销「不对」：图标换回来。
    func undo(_ finding: SubscriptionIconFinding) {
        guard let rejection = rejections.removeValue(forKey: finding.key) else { return }
        store.undoRejection(rejection)
    }

    /// 清单关上了：把还说着不对的告诉服务端，失败不提示。
    ///
    /// - Parameter api: 报错接口。
    func reportRejections(api: SubscriptionIconAPI) async {
        let names = findings.filter { rejections[$0.key] != nil }.map(\.name)
        for name in names {
            try? await api.report(name: name, region: region)
        }
    }
}

/// 「刚找到的图标」清单：每个图标一张手绘卡片，写明从哪来；认错的点「不对」，那一行换回分类图标。
struct SubscriptionIconFindingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    /// 未登录时在反馈页点「登录」用：先关掉整个清单弹层，以及外层的语音订阅弹层或聊天页，再打开登录页，登录页在它们之下。
    @Environment(SignInPresentation.self) private var signInPresentation
    /// 语音状态：订阅页从语音卡片弹层或聊天页进入时，点「登录」要把外层一并关掉，否则根视图上的登录页被挡住；从 Tab 进入时可能没有注入，所以是可选的。
    @Environment(VoiceBookkeepingState.self) private var voice: VoiceBookkeepingState?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 这次打开的清单。
    let session: SubscriptionIconFindingsSession

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(text("subscription.icon.findings.intro"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .padding(.bottom, 4)
                ForEach(session.findings) { finding in
                    SubscriptionIconFindingCard(
                        finding: finding,
                        isRejected: session.isRejected(finding),
                        onReject: {
                            AppHaptics.play(.tap)
                            withAnimation(animation) { session.reject(finding) }
                        },
                        onUndo: {
                            AppHaptics.play(.restore)
                            withAnimation(animation) { session.undo(finding) }
                        }
                    )
                }
                Text(text("subscription.icon.findings.footer"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .padding(.top, 2)
            }
            .padding(.horizontal, 20)
            .padding(.top, 6)
            .padding(.bottom, 24)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .paperPage()
        .navigationTitle(text("subscription.icon.findings.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(text("common.close"), systemImage: "xmark") { dismiss() }
            }
        }
        .navigationDestination(for: SubscriptionIconFeedbackRequest.self) { request in
            // dismiss 取的是清单弹层根页面的，关掉的是整个弹层，而不只是退回清单
            FeedbackView(initialDraft: request.draft, onSignIn: {
                dismiss()
                voice?.isSubscriptionsPresented = false
                voice?.isChatPresented = false
                signInPresentation.present(reason: .feedback)
            })
        }
    }

    /// 换图标、展开「告诉我们」的动画。
    private var animation: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.4, bounce: 0.12)
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 清单里的一张卡片：图标、订阅名、从哪来，右边「不对」；说了不对后换成分类图标，右边「撤销」，
/// 下面多一行「去意见反馈说一声」，点了打开写好草稿的意见反馈。
private struct SubscriptionIconFindingCard: View {
    @Environment(\.locale) private var locale

    /// 清单项。
    let finding: SubscriptionIconFinding

    /// 是否已经说了不对。
    let isRejected: Bool

    /// 点了「不对」。
    let onReject: () -> Void

    /// 点了「撤销」。
    let onUndo: () -> Void

    var body: some View {
        let seed = finding.key.handDrawnSeed
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                SubscriptionServiceIcon(iconURL: isRejected ? nil : finding.iconURL, size: 36, animatesArrival: true) {
                    Image(systemName: finding.symbolName)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 36, height: 36)
                        .background(Color.accentColor.opacity(0.08), in: HandDrawnBlob(seed: seed))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(finding.name)
                        .font(.body.weight(.medium))
                        .foregroundStyle(isRejected ? Color.secondary : Color.primary)
                        .lineLimit(2)
                    if let detail {
                        Text(detail)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .contentTransition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                if isRejected {
                    Button(text("subscription.icon.findings.undo"), action: onUndo)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .buttonStyle(.plain)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("subscription-icon-finding-undo-\(finding.key)")
                } else {
                    Button(action: onReject) {
                        Text(text("subscription.icon.findings.wrong"))
                            .font(.subheadline)
                            .foregroundStyle(Color.primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background {
                                HandDrawnBox(cornerRadius: 14, seed: seed &+ 1)
                                    .stroke(
                                        Color.primary.opacity(0.4),
                                        style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round)
                                    )
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("subscription-icon-finding-wrong-\(finding.key)")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            if isRejected {
                HandDrawnRule(seed: seed &+ 2)
                    .stroke(Color.primary.opacity(0.28), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                    .frame(height: 3)
                    .padding(.horizontal, 14)
                    .accessibilityHidden(true)
                NavigationLink(value: SubscriptionIconFeedbackRequest(
                    draft: SubscriptionIconFeedbackDraft.text(name: finding.name, source: finding.source, locale: locale)
                )) {
                    HStack {
                        Text(text("subscription.icon.findings.tell"))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.primary)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("subscription-icon-finding-tell-\(finding.key)")
                .transition(.opacity)
            }
        }
        .padding(.vertical, 4)
        .ledgerFormBorder(seed: seed &+ 3)
    }

    /// 名字下面那一行：说了不对后写「已换回分类图标」，否则写从哪来。
    private var detail: String? {
        if isRejected {
            return text("subscription.icon.findings.rejected")
        }
        return finding.source?.text(locale: locale)
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
