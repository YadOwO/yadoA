import Testing
import UserNotifications
@testable import yadoA

@Suite("系统权限")
struct SystemPermissionTests {
    @Test("已授权、临时授权和短期授权都算能发通知")
    func allowedNotificationStatuses() {
        #expect(SystemPermission.isNotificationAllowed(.authorized))
        #expect(SystemPermission.isNotificationAllowed(.provisional))
        #expect(SystemPermission.isNotificationAllowed(.ephemeral))
    }

    @Test("没问过和拒绝过都不能发通知")
    func blockedNotificationStatuses() {
        #expect(!SystemPermission.isNotificationAllowed(.notDetermined))
        #expect(!SystemPermission.isNotificationAllowed(.denied))
    }
}
