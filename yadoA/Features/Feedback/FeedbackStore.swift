import Foundation
import Observation

/// 意见反馈的未读回复数，供「我的」入口和底部「我的」Tab 的角标共用。
///
/// 以服务端为准，只保存在内存里：App 启动、回到前台、进入「我的」时刷新；反馈页标记已读后用服务端带回的条数就地更新。
/// 未读数记着所属账号：换账号或退出登录后立即清零，旧账号晚到的结果不会记到当前账号上。
/// 账号按“服务器地区:用户 ID”区分（`ServerRegion.accountKey(for:)`），同一个用户 ID 换了服务器地区也算换账号。
/// 写入都编号：刷新在发起时取号，标记已读在结果回来时取号，晚到的旧刷新结果不再覆盖更新的条数。
@Observable
final class FeedbackStore {
    /// 当前账号未读的团队回复条数；未登录或还没取到时为 0。
    private(set) var unreadCount = 0

    /// 当前未读数所属的账号键（“服务器地区:用户 ID”）。
    private var ownerKey: String?

    /// 下一次写入的序号。
    private var nextWriteToken = 0

    /// 最近一次生效写入的序号；更早的结果晚到时丢弃。
    private var appliedWriteToken = 0

    /// 意见反馈接口。
    private let api: FeedbackServing

    /// 读取当前登录账号 ID 的动作；未登录时返回 nil。
    private let currentUserID: () -> String?

    /// 读取当前服务器地区的动作；未读数按地区区分。
    private let currentServerRegion: () -> ServerRegion

    /// 当前是否允许联网：中国大陆地区同意隐私政策之前为 false，此时刷新未读数直接返回，不发请求。
    private let isNetworkAllowed: () -> Bool

    /// 创建未读状态。
    ///
    /// - Parameters:
    ///   - api: 意见反馈接口。
    ///   - currentUserID: 读取当前登录账号 ID 的动作。
    ///   - currentServerRegion: 读取当前服务器地区的动作，默认读登录时存下的地区。
    ///   - isNetworkAllowed: 查询当前是否允许联网的动作，默认恒为允许。
    init(
        api: FeedbackServing,
        currentUserID: @escaping () -> String?,
        currentServerRegion: @escaping () -> ServerRegion = { ServerRegion.current },
        isNetworkAllowed: @escaping () -> Bool = { true }
    ) {
        self.api = api
        self.currentUserID = currentUserID
        self.currentServerRegion = currentServerRegion
        self.isNetworkAllowed = isNetworkAllowed
    }

    /// 用登录状态创建：凭证取自公共服务的 access token，账号取 Logto 用户 ID。
    ///
    /// - Parameters:
    ///   - authStore: 全局登录状态。
    ///   - isNetworkAllowed: 查询当前是否允许联网的动作，默认恒为允许。
    convenience init(authStore: AuthStore, isNetworkAllowed: @escaping () -> Bool = { true }) {
        self.init(
            api: FeedbackAPI(authStore: authStore),
            currentUserID: { authStore.userID },
            isNetworkAllowed: isNetworkAllowed
        )
    }

    /// 从服务端刷新未读数；未登录时清零，失败时保留原值；不允许联网时什么都不做（不清零，也不取号）。
    func refreshUnread() async {
        guard isNetworkAllowed() else { return }
        guard let owner = currentOwnerKey() else {
            clear()
            return
        }
        adopt(owner)
        let token = beginWrite()
        guard let count = try? await api.fetchUnreadCount() else { return }
        guard ownerKey == owner, currentOwnerKey() == owner, token >= appliedWriteToken else { return }
        appliedWriteToken = token
        unreadCount = count
    }

    /// 反馈页标记已读后，用服务端带回的未读数就地更新；期间换了账号或退出登录时丢弃。
    ///
    /// - Parameters:
    ///   - count: 标记已读后的未读条数。
    ///   - userID: 标记已读时的账号。
    func applyUnreadCount(_ count: Int, for userID: String) {
        guard currentUserID() == userID, let owner = currentOwnerKey() else { return }
        adopt(owner)
        appliedWriteToken = beginWrite()
        unreadCount = count
    }

    /// 当前登录账号的账号键：服务器地区加用户 ID（`ServerRegion.accountKey(for:)`）；未登录时为 nil。
    private func currentOwnerKey() -> String? {
        currentUserID().map { currentServerRegion().accountKey(for: $0) }
    }

    /// 登记一次即将写入的操作。
    ///
    /// - Returns: 本次写入的序号，比之前的都大。
    private func beginWrite() -> Int {
        nextWriteToken += 1
        return nextWriteToken
    }

    /// 切到指定账号；与当前未读数所属账号不同时先清零。
    ///
    /// - Parameter owner: 当前登录账号的账号键。
    private func adopt(_ owner: String) {
        guard ownerKey != owner else { return }
        clear()
        ownerKey = owner
    }

    /// 清零并解除账号归属。
    private func clear() {
        unreadCount = 0
        ownerKey = nil
    }
}
