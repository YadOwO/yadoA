import AVFoundation
import SwiftUI
import UIKit
import UserNotifications

/// 系统权限（通知、相机等）的统一入口。
///
/// 规则：
/// - 不缓存权限状态。用户随时能在系统设置里关掉，每次用之前都现查，这几个查询都很便宜。
/// - 还没问过时在用到的那一刻请求，系统只会弹这一次窗。
/// - 拒绝过的系统不会再弹，不能静默失败：说明原因，给「去设置」。
/// - 后台才生效的功能（例如通知提醒）App 里的开关不跟着系统改，保留用户的选择；
///   页面出现和 App 回到前台时现查一次，开关开着但系统关了就在旁边提示，到系统里打开后自动恢复。
///
/// 麦克风和语音识别在 `VoiceSpeechRecognizer.requestPermission()`、`validatePermission` 里，按同样的规则处理；面容 ID 见 `DeviceOwnerAuthenticator`。
@MainActor
enum SystemPermission {
    /// 现在能不能发通知；只读状态，不弹窗。
    ///
    /// 临时授权（provisional）和 App Clip 的短期授权（ephemeral）都算能发。
    static func isNotificationAllowed() async -> Bool {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        return isNotificationAllowed(status)
    }

    /// 现在能不能弹通知横幅：正式授权（或 App Clip 的短期授权）且没关掉横幅；只读状态，不弹窗。
    ///
    /// 临时授权（provisional）只静默送进通知中心，不弹横幅，不算。
    static func canShowNotificationBanner() async -> Bool {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return canShowNotificationBanner(status: settings.authorizationStatus, alertSetting: settings.alertSetting)
    }

    /// 这个通知授权状态和横幅设置能不能弹横幅。
    ///
    /// - Parameters:
    ///   - status: 系统返回的通知授权状态。
    ///   - alertSetting: 系统返回的横幅（提醒）设置。
    nonisolated static func canShowNotificationBanner(
        status: UNAuthorizationStatus,
        alertSetting: UNNotificationSetting
    ) -> Bool {
        (status == .authorized || status == .ephemeral) && alertSetting == .enabled
    }

    /// 这个通知授权状态是否能发通知。
    ///
    /// - Parameter status: 系统返回的通知授权状态。
    nonisolated static func isNotificationAllowed(_ status: UNAuthorizationStatus) -> Bool {
        switch status {
        case .authorized, .provisional, .ephemeral:
            true
        case .notDetermined, .denied:
            false
        @unknown default:
            false
        }
    }

    /// 要用相机之前调用：没问过时弹系统窗，问过的直接返回结果。
    ///
    /// - Returns: 能不能用相机；拒绝过或被家长控制限制时为 `false`，由调用方提示去设置。
    static func requestCameraAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .video)
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }

    /// 提示里点「去设置」时调用：从没问过通知权限时就地弹系统窗，拒绝过的才打开系统设置。
    ///
    /// 订阅会经同步和备份带到新手机，新手机上的 App 可能从没要过通知权限；
    /// 这时系统设置里还没有本 App 的通知开关，直接去设置也打不开，所以先请求一次。
    ///
    /// - Returns: 现在能不能发通知；拒绝过时为 `false`，同时已打开系统设置。
    static func requestNotificationAccessOrOpenSettings() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        if status == .notDetermined {
            return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        }
        if isNotificationAllowed(status) {
            return true
        }
        openAppSettings()
        return false
    }

    /// 打开系统设置里本 App 的那一页。
    static func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

/// 某项功能开着、但系统权限被关掉时，跟在开关下面的一行提示和「去设置」。
///
/// 不做红色警告，用次要文字，和页面其他说明一样安静。
struct SystemPermissionOffNotice: View {
    @Environment(\.locale) private var locale

    /// 已本地化的说明，例如「系统通知已关闭，收不到每日提醒。」
    let message: String

    /// 能不能发通知的状态；点「去设置」时就地请求权限，结果写回这里，提示随之消失。
    @Binding var isAllowed: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "bell.slash")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(AccountLocalization.string("reminder.denied.settings", locale: locale)) {
                Task { isAllowed = await SystemPermission.requestNotificationAccessOrOpenSettings() }
            }
            .font(.footnote.weight(.medium))
            .buttonStyle(.borderless)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            Task { isAllowed = await SystemPermission.requestNotificationAccessOrOpenSettings() }
        }
    }
}

extension View {
    /// 页面出现和 App 回到前台时现查一次通知权限，写进传入的状态。
    ///
    /// 用户可能刚从系统设置回来，所以回到前台也要查；不弹窗。
    ///
    /// - Parameter isAllowed: 接收结果的状态。
    func refreshesNotificationPermission(into isAllowed: Binding<Bool>) -> some View {
        modifier(NotificationPermissionRefresher(isAllowed: isAllowed))
    }
}

/// `refreshesNotificationPermission(into:)` 的实现。
private struct NotificationPermissionRefresher: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase

    @Binding var isAllowed: Bool

    func body(content: Content) -> some View {
        content
            .task { isAllowed = await SystemPermission.isNotificationAllowed() }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                Task { isAllowed = await SystemPermission.isNotificationAllowed() }
            }
    }
}
