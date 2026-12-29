import Foundation

/// 截图记账拿不准时怎么办：交给 AI，还是问用户。截图记账页里是一个开关「拿不准时交给 AI」，存在本机偏好设置。
///
/// 两种都先在手机上按规则读，样样认准的直接记，不联网、不扣点：
/// - `ai`（开着，默认）：拿不准的交给 AI，认准的几项不变；要登录、联网，用到 AI 才扣点。
/// - `onDevice`（关着）：拿不准的弹窗问用户，截图不出手机。
///
/// 1.8 及以前是「AI 识别」「本机识别」二选一，存的值没变，老用户的选择照旧。
enum ScreenshotRecognitionMode: String, CaseIterable, Identifiable {
    case ai
    case onDevice

    var id: String { rawValue }

    /// 偏好设置里的键；截图记账页用 `@AppStorage` 读写同一个键。
    static let storageKey = "screenshotBookkeeping.recognitionMode"

    /// 没选过时交给 AI，和这个功能一开始的行为一致。
    static let defaultMode: ScreenshotRecognitionMode = .ai

    /// 现在选的识别方式；后台记账时现读，不缓存。
    ///
    /// - Parameter defaults: 偏好设置；测试注入临时的一份。
    /// - Returns: 选过的方式，没选过或存的值认不出时为 `defaultMode`。
    static func current(defaults: UserDefaults = .standard) -> ScreenshotRecognitionMode {
        defaults.string(forKey: storageKey).flatMap(ScreenshotRecognitionMode.init(rawValue:)) ?? defaultMode
    }
}
