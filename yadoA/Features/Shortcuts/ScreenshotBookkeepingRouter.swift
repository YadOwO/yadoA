import ImageIO
import Observation
import UIKit

/// 一次截图录入会话；图片仅保留在内存中，不写入账本或照片库。
struct ScreenshotBookkeepingRequest: Identifiable {
    let id = UUID()
    let image: UIImage

    /// 记到哪本：开始处理这张截图时翻开的那本，表单默认选中它。
    let ledger: VoiceLedgerTarget

    /// 先弹出「AI 记账说明」，同意了让 AI 记这张；为 nil 时只是手动记账。
    let consentFlow: ScreenshotConsentFlow?

    /// 对输入限制大小并按方向解码，避免超大图片造成全尺寸解码开销。
    ///
    /// - Parameters:
    ///   - data: 快捷指令传来的原始图片。
    ///   - ledger: 记到哪本。
    ///   - asksAIConsent: 是否因为没同意「AI 记账说明」才打开 App。
    init(data: Data, ledger: VoiceLedgerTarget = .daily, asksAIConsent: Bool = false) throws {
        guard !data.isEmpty else { throw ScreenshotBookkeepingError.invalidImage }
        guard data.count <= 20 * 1_024 * 1_024 else {
            throw ScreenshotBookkeepingError.imageTooLarge
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2_048,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary)
        else { throw ScreenshotBookkeepingError.invalidImage }
        image = UIImage(cgImage: thumbnail)
        self.ledger = ledger
        consentFlow = asksAIConsent ? ScreenshotConsentFlow(imageData: data, ledger: ledger) : nil
    }
}

/// 快捷指令与应用界面共用的单一交接入口，避免重复触发覆盖正在填写的内容。
@MainActor
@Observable
final class ScreenshotBookkeepingRouter {
    static let shared = ScreenshotBookkeepingRouter()

    /// 保留请求直到录入页面完成关闭，再由展示容器释放图片。
    var request: ScreenshotBookkeepingRequest?

    /// 快捷指令因为没登录打开了 App，等根视图打开登录页；根视图打开后清掉。
    var isSignInRequested = false

    /// 快捷指令因为不是会员打开了 App，等根视图打开会员页；根视图打开后清掉。
    var isMembershipRequested = false

    /// 接收失败不改变已有会话，也不会写入任何流水。
    ///
    /// - Parameters:
    ///   - data: 快捷指令传来的原始图片。
    ///   - ledger: 记到哪本；为空时取现在翻开的那本。
    ///   - asksAIConsent: 是否因为没同意「AI 记账说明」才打开 App；是的话在表单上直接弹出说明。
    func receive(_ data: Data, ledger: VoiceLedgerTarget? = nil, asksAIConsent: Bool = false) throws {
        guard request == nil else { throw ScreenshotBookkeepingError.alreadyEditing }
        request = try ScreenshotBookkeepingRequest(
            data: data, ledger: ledger ?? SmallLedgerShelf.shared.recordingTarget, asksAIConsent: asksAIConsent
        )
        // 截图记账打开了 App，这次不弹「发现新版本」，免得挡住记账
        AppUpdateNotice.shared.suppressForThisVisit()
    }

    /// 请求根视图打开登录页；冷启动时保留到根视图出现。
    func requestSignIn() {
        isSignInRequested = true
        AppUpdateNotice.shared.suppressForThisVisit()
    }

    /// 请求根视图打开会员页；冷启动时保留到根视图出现。
    func requestMembership() {
        isMembershipRequested = true
        AppUpdateNotice.shared.suppressForThisVisit()
    }
}

/// 直接交由快捷指令显示的可恢复输入错误。
enum ScreenshotBookkeepingError: Error, LocalizedError, Equatable {
    case invalidImage
    case imageTooLarge
    case alreadyEditing
    /// 没有记上，附带原因；弹不出通知横幅时作为出错原因在快捷指令里显示。
    case notRecorded(String)

    var errorDescription: String? {
        switch self {
        case .invalidImage:
            String(localized: "shortcut.screenshot.error.invalid")
        case .imageTooLarge:
            String(localized: "shortcut.screenshot.error.large")
        case .alreadyEditing:
            String(localized: "shortcut.screenshot.error.busy")
        case let .notRecorded(message):
            message
        }
    }
}
