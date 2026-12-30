import Observation
import SwiftUI

// 怎么打开订阅详情页：在哪个导航栈里推入、通知点进来怎么找到它。
//
// 详情页尽量用推入：「我的」里走 `ProfileRoute.subscriptionDetail`，宽屏两栏时在右栏里往下推，开合折叠屏时路径保留；
// AI 对话里走它自己的导航路径；卡片上点开的订阅列表弹层有自己的导航栈。都由外层把「打开」动作放进环境，
// 订阅列表、周期记账列表这些页面只管调用它；取不到时（别的弹层里）在当前导航栈里直接推入。

/// 打开一条订阅详情的动作：由持有导航路径的外层（「我的」、AI 对话、订阅弹层）提供，往路径里加一页。
struct UserSubscriptionDetailOpenAction {
    /// 外层往路径里加详情页的处理。
    private let handler: (UUID) -> Void

    /// 创建打开动作。
    ///
    /// - Parameter handler: 收到订阅 UUID 后往路径里加详情页。
    init(_ handler: @escaping (UUID) -> Void) {
        self.handler = handler
    }

    /// 打开这条订阅的详情。
    ///
    /// - Parameter subscriptionID: 订阅 UUID。
    func callAsFunction(_ subscriptionID: UUID) {
        handler(subscriptionID)
    }
}

/// 打开订阅页的动作：周期记账「从订阅带来的」那组标题右边用；由「我的」提供，往路径里加一页。
struct UserSubscriptionListOpenAction {
    /// 外层往路径里加订阅页的处理。
    private let handler: () -> Void

    /// 创建打开动作。
    ///
    /// - Parameter handler: 往路径里加订阅页。
    init(_ handler: @escaping () -> Void) {
        self.handler = handler
    }

    /// 打开订阅页。
    func callAsFunction() {
        handler()
    }
}

/// `UserSubscriptionListOpenAction` 的环境键。
private nonisolated struct UserSubscriptionListOpenKey: EnvironmentKey {
    static var defaultValue: UserSubscriptionListOpenAction? { nil }
}

/// `UserSubscriptionDetailOpenAction` 的环境键。
private nonisolated struct UserSubscriptionDetailOpenKey: EnvironmentKey {
    static var defaultValue: UserSubscriptionDetailOpenAction? { nil }
}

extension EnvironmentValues {
    /// 打开订阅详情的动作；「我的」Tab、AI 对话和订阅弹层里有值，别处为 `nil`。
    nonisolated var subscriptionDetailOpen: UserSubscriptionDetailOpenAction? {
        get { self[UserSubscriptionDetailOpenKey.self] }
        set { self[UserSubscriptionDetailOpenKey.self] = newValue }
    }

    /// 打开订阅页的动作；只有「我的」Tab 里有值，别处（AI 对话、卡片弹层）为 `nil`，不显示入口。
    nonisolated var subscriptionListOpen: UserSubscriptionListOpenAction? {
        get { self[UserSubscriptionListOpenKey.self] }
        set { self[UserSubscriptionListOpenKey.self] = newValue }
    }
}

extension View {
    /// 页面里点订阅时的兜底：环境里没有打开动作（例如别的弹层里的周期记账列表）时，在当前导航栈里推入详情。
    ///
    /// - Parameter subscriptionID: 要推入的订阅；页面把它设成某条订阅就推入，返回时系统置回 `nil`。
    func subscriptionDetailFallbackDestination(_ subscriptionID: Binding<UUID?>) -> some View {
        navigationDestination(item: subscriptionID) { id in
            UserSubscriptionDetailView(subscriptionID: id)
        }
    }
}

/// 卡片上点开订阅时的弹层：根页面是订阅列表，点开的那条直接推在上面，返回就是全部订阅。
///
/// 列表里再点别的订阅也推在这个弹层自己的导航栈里。
struct UserSubscriptionSheetStack: View {
    @Environment(\.locale) private var locale

    /// 关掉弹层。
    private let onClose: () -> Void

    /// 弹层里的导航路径：推入的详情页。
    @State private var path: [UUID]

    /// 创建弹层内容。
    ///
    /// - Parameters:
    ///   - initialDetailID: 打开时直接推入的订阅；为 `nil` 时停在列表。
    ///   - onClose: 点关闭按钮。
    init(initialDetailID: UUID?, onClose: @escaping () -> Void) {
        self.onClose = onClose
        _path = State(initialValue: initialDetailID.map { [$0] } ?? [])
    }

    var body: some View {
        NavigationStack(path: $path) {
            UserSubscriptionListView()
                .toolbar {
                    // 列表右侧已有新建按钮，关闭放在左侧
                    ToolbarItem(placement: .cancellationAction) {
                        Button(AccountLocalization.string("common.close", locale: locale), systemImage: "xmark", action: onClose)
                    }
                }
                .navigationDestination(for: UUID.self) { id in
                    UserSubscriptionDetailView(subscriptionID: id)
                }
        }
        .environment(\.subscriptionDetailOpen, UserSubscriptionDetailOpenAction { id in
            guard path.last != id else { return }
            path.append(id)
        })
    }
}

// MARK: - 通知点进来

/// 点订阅提醒要打开的详情；由通知代理交给 `AppNotificationRouter`，根导航取走后切到「我的」打开。
nonisolated struct UserSubscriptionOpenRequest: Equatable, Identifiable, Sendable {
    /// 每次点通知都是新的请求，连点同一条也会再打开一次。
    let id: UUID

    /// 要打开的订阅。
    let subscriptionID: UUID

    /// 是否展开「怎么退订」：点了试用提醒上的「去取消」。
    let expandsCancelGuide: Bool

    /// 创建请求。
    init(subscriptionID: UUID, expandsCancelGuide: Bool, id: UUID = UUID()) {
        self.id = id
        self.subscriptionID = subscriptionID
        self.expandsCancelGuide = expandsCancelGuide
    }

    /// 从点通知的结果里认出要打开的订阅：通知是订阅提醒、带着订阅 UUID 才打开；「留着」只是收起，不打开。
    ///
    /// 每日记账提醒没有订阅 UUID，返回 `nil`，照旧只是打开 App。
    ///
    /// - Parameters:
    ///   - userInfo: 通知内容里的 `userInfo`。
    ///   - actionIdentifier: 用户点的是通知本身还是哪个按钮。
    /// - Returns: 打开请求；不用打开详情时为 `nil`。
    static func make(userInfo: [AnyHashable: Any], actionIdentifier: String) -> UserSubscriptionOpenRequest? {
        guard actionIdentifier != UserSubscriptionReminder.keepActionIdentifier,
              let text = userInfo[UserSubscriptionReminder.subscriptionIDKey] as? String,
              let subscriptionID = UUID(uuidString: text)
        else { return nil }
        return UserSubscriptionOpenRequest(
            subscriptionID: subscriptionID,
            expandsCancelGuide: actionIdentifier == UserSubscriptionReminder.cancelActionIdentifier
        )
    }
}

/// 通知点进来以后要去的地方：通知代理写进来，根导航（`AppTabView`）看到后切过去并清空。
///
/// 冷启动时代理可能比根导航先收到点击，所以请求先存在这里，等根导航出现时再取走。
@MainActor
@Observable
final class AppNotificationRouter {
    /// App 里唯一的一份。
    static let shared = AppNotificationRouter()

    /// 等着打开的订阅详情；根导航取走后置为 `nil`。
    var pendingSubscription: UserSubscriptionOpenRequest?
}
