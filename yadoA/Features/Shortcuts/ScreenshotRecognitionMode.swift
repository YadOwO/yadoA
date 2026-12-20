import Foundation

/// 截图记账怎么读截图：交给 AI，还是在手机上按规则读。用户在截图记账页里选，存在本机偏好设置。
///
/// - AI 识别：什么付款截图都能认，分类更准；要登录、联网，每张扣 AI 点数。
/// - 本机识别：系统自带的文字识别加固定规则，免费、不联网、截图不出手机；只认微信、支付宝等付款结果页和账单详情页。
enum ScreenshotRecognitionMode: String, CaseIterable, Identifiable {
    case ai
    case onDevice

    var id: String { rawValue }

    /// 偏好设置里的键；截图记账页用 `@AppStorage` 读写同一个键。
    static let storageKey = "screenshotBookkeeping.recognitionMode"

    /// 没选过时用 AI 识别，和这个功能一开始的行为一致。
    static let defaultMode: ScreenshotRecognitionMode = .ai

    /// 现在选的识别方式；后台记账时现读，不缓存。
    ///
    /// - Parameter defaults: 偏好设置；测试注入临时的一份。
    /// - Returns: 选过的方式，没选过或存的值认不出时为 `defaultMode`。
    static func current(defaults: UserDefaults = .standard) -> ScreenshotRecognitionMode {
        defaults.string(forKey: storageKey).flatMap(ScreenshotRecognitionMode.init(rawValue:)) ?? defaultMode
    }
}

extension ScreenshotRecognitionMode {
    /// 文案 key 里的这一段：`shortcut.screenshot.mode.<这一段>.title`。
    var localizationKey: String {
        switch self {
        case .ai: "ai"
        case .onDevice: "on_device"
        }
    }
}
