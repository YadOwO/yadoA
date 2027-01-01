import SwiftUI

/// 登错了账号：买过的东西或这本账绑在另一个芽豆账号上，换回那个账号登录就能解决。
///
/// 只收有明确解决办法的，断网、服务端出错不算。写在记账页汇总框底下的小纸条上（`HomeTopHint`），点开是 `AccountMismatchSheet`。
enum AccountMismatch: String, CaseIterable, Identifiable {
    /// 这个 Apple 账号的会员绑在另一个芽豆账号上。
    case membership

    /// 有一笔点数是用另一个芽豆账号买的，还没到账。
    case points

    /// 本机账本在和另一个芽豆账号同步，当前账号接不上，同步已经停了。
    case ledger

    var id: String { rawValue }

    /// 该提醒哪一种；解决办法都是换回原来的账号，同时有几种时只说最要紧的。
    ///
    /// - Parameters:
    ///   - isSignedIn: 是否已登录；没登录时不算登错账号。
    ///   - hasMembershipElsewhere: 会员是否绑在另一个账号上，见 `MembershipStore.hasMembershipElsewhere(transactionIDs:)`。
    ///   - purchasesElsewhere: 服务端说属于另一个账号的交易，见 `AIPointsShop.otherAccountPurchases`。
    ///   - isLedgerSyncedElsewhere: 本机账本是否开着另一个账号的同步。
    /// - Returns: 要提醒的那一种；没有时为 nil。
    static func make(
        isSignedIn: Bool,
        hasMembershipElsewhere: Bool,
        purchasesElsewhere: [UInt64: String],
        isLedgerSyncedElsewhere: Bool
    ) -> AccountMismatch? {
        guard isSignedIn else { return nil }
        if hasMembershipElsewhere { return .membership }
        // 会员交易归上面那种管：到期的、家人共享来的不该说成「有点数没到账」
        if purchasesElsewhere.values.contains(where: { MembershipStore.period(forProductID: $0) == nil }) { return .points }
        return isLedgerSyncedElsewhere ? .ledger : nil
    }

    /// 纸条上那一句，也是说明弹层的标题。
    var titleKey: String { "home.account_mismatch.\(rawValue).title" }

    /// 为什么会这样。
    var reasonKey: String { "home.account_mismatch.\(rawValue).reason" }

    /// 怎么解决，一步一行。
    ///
    /// - Parameter asksAboutLocalData: 退出登录时会不会问本机数据留不留（本机数据绑定着当前账号时会问）。
    ///   会问时要写明选「保留在本机」，选错了换回原账号后账本是空的。
    func stepsKey(asksAboutLocalData: Bool) -> String {
        if self == .ledger { return "home.account_mismatch.ledger.steps" }
        return asksAboutLocalData ? "home.account_mismatch.steps.synced" : "home.account_mismatch.steps"
    }
}

/// 登错账号的说明：为什么、怎么换回去，想不起账号时去哪问。高度随内容的贴底弹层。
struct AccountMismatchSheet: View {
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss

    /// 是哪一种。
    let mismatch: AccountMismatch

    /// 退出登录时会不会问本机数据留不留，见 `AccountMismatch.stepsKey(asksAboutLocalData:)`。
    let asksAboutLocalData: Bool

    /// 要去「我的」里的哪一页；调用方先收起弹层再打开。
    let onOpen: (ProfileRoute) -> Void

    var body: some View {
        LightConsentPrompt(
            title: text(mismatch.titleKey),
            message: Text(text(mismatch.reasonKey) + "\n\n" + text(mismatch.stepsKey(asksAboutLocalData: asksAboutLocalData))),
            agreeTitle: text("home.account_mismatch.settings"),
            declineTitle: text("common.close"),
            agreeIdentifier: "account-mismatch-settings",
            declineIdentifier: "account-mismatch-close",
            onAgree: { onOpen(.settings) },
            onDecline: { dismiss() }
        ) {
            Text(text("home.account_mismatch.help"))
                .fixedSize(horizontal: false, vertical: true)
            Button {
                onOpen(.feedback)
            } label: {
                Text(text("feedback.title"))
                    .underline()
                    .foregroundStyle(Color.primary)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("account-mismatch-feedback")
        }
        .lightConsentSheet()
    }

    /// 按应用当前语言解析文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 记账页判断有没有登错账号、打开说明弹层的那部分。
struct AccountMismatchHost: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 去「我的」里某一页的动作；预览里为 nil。
    @Environment(\.profileRouteOpen) private var profileRouteOpen
    @Environment(AuthStore.self) private var authStore: AuthStore?
    @Environment(AIPointsShop.self) private var shop: AIPointsShop?
    @Environment(MembershipStore.self) private var membership: MembershipStore?
    @Environment(SyncLifecycle.self) private var syncLifecycle: SyncLifecycle?
    @Environment(PrivacyAgreementStore.self) private var privacyAgreement: PrivacyAgreementStore?

    #if DEBUG
    /// 「开发」页指定要看的那一种；没指定时按真实状态。
    @AppStorage(AccountMismatchDebug.storageKey) private var debugMismatch: String?
    #endif

    /// 现在该提醒的那一种；存一份是为了让纸条带动画地露出和收起。
    @Binding var mismatch: AccountMismatch?

    /// 正在看说明的那一种，非空时弹出弹层。
    @Binding var opened: AccountMismatch?

    /// 弹层收起后要去的页面。
    @State private var pendingRoute: ProfileRoute?

    func body(content: Content) -> some View {
        content
            .onChange(of: current, initial: true) { _, latest in
                withAnimation(HomeHintMotion.dismissal(reduceMotion: reduceMotion)) {
                    mismatch = latest
                }
            }
            .onChange(of: authStore?.userID, initial: true) { _, userID in
                HomeHintDismissals.shared.noteSignedIn(userID: userID)
            }
            .sheet(item: $opened, onDismiss: openPendingRoute) { mismatch in
                AccountMismatchSheet(mismatch: mismatch, asksAboutLocalData: asksAboutLocalData) { route in
                    pendingRoute = route
                    opened = nil
                }
            }
    }

    /// 按登录、会员、充值和同步的状态算出来的那一种。离线模式下不提醒：设置里没有退出登录，换不了账号。
    private var current: AccountMismatch? {
        #if DEBUG
        if let debugMismatch, let mismatch = AccountMismatch(rawValue: debugMismatch) { return mismatch }
        #endif
        guard let authStore, privacyAgreement?.allowsNetwork ?? true else { return nil }
        let purchases = shop?.otherAccountPurchases ?? [:]
        return AccountMismatch.make(
            isSignedIn: authStore.isAuthenticated,
            hasMembershipElsewhere: membership?.hasMembershipElsewhere(transactionIDs: Set(purchases.keys)) ?? false,
            purchasesElsewhere: purchases,
            // 关掉了同步的人没在等它同步，不打扰
            isLedgerSyncedElsewhere: syncLifecycle.map {
                $0.state.isEnabled && $0.isBoundToAnotherAccount(than: authStore.userID)
            } ?? false
        )
    }

    /// 和设置页退出登录时的判断一致：本机数据绑定着当前账号时会问留不留。
    private var asksAboutLocalData: Bool {
        guard let userID = authStore?.userID else { return false }
        return syncLifecycle?.state.boundUserID == userID
    }

    /// 弹层收完再切页面，不然新页面会被它挡住。
    private func openPendingRoute() {
        guard let route = pendingRoute else { return }
        pendingRoute = nil
        profileRouteOpen?.open(route)
    }
}

#if DEBUG
/// 「开发 › 引导和弹窗」里指定首页写哪一种登错账号的提醒：真的登错账号不好造，看样子用。
enum AccountMismatchDebug {
    /// 存在 UserDefaults 里的键，值是 `AccountMismatch` 的原始值。
    static let storageKey = "developer.accountMismatch"
}
#endif

// MARK: - 去「我的」里的页面

/// 从别的 Tab 切到「我的」、打开其中一页的动作，由持有导航路径的根导航提供。
struct ProfileRouteOpenAction {
    /// 切到「我的」并打开这一页。
    let open: (ProfileRoute) -> Void
}

/// `ProfileRouteOpenAction` 的环境键。
private nonisolated struct ProfileRouteOpenKey: EnvironmentKey {
    static var defaultValue: ProfileRouteOpenAction? { nil }
}

extension EnvironmentValues {
    /// 去「我的」里某一页的动作；记账 Tab 里有值，别处为 `nil`。
    nonisolated var profileRouteOpen: ProfileRouteOpenAction? {
        get { self[ProfileRouteOpenKey.self] }
        set { self[ProfileRouteOpenKey.self] = newValue }
    }
}

#Preview {
    Color(.paperBackground)
        .sheet(isPresented: .constant(true)) {
            AccountMismatchSheet(mismatch: .membership, asksAboutLocalData: true) { _ in }
        }
}
