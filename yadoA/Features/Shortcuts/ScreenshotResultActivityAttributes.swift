import ActivityKit
import Foundation

/// 截图记账记好后在灵动岛里提示的一笔（没有灵动岛的 iPhone 上是顶部落下的卡片）。
///
/// App 和小组件扩展共用：App 在后台记好后开始显示（`ScreenshotResultActivity`），画面由小组件扩展的
/// `ScreenshotResultActivityWidget` 画。文字都由 App 按它自己的界面语言写好再交过来，小组件只管摆。
nonisolated struct ScreenshotResultActivityAttributes: ActivityAttributes {
    /// 显示的内容。
    nonisolated struct ContentState: Codable, Hashable {
        /// 主行：备注，没写备注时为分类名称，例如「星巴克」。
        var title: String

        /// 副行：分类 · 账户，例如「餐饮 · 微信」；都没有时为空字符串。
        var subtitle: String

        /// 带正负号的金额，例如「-¥25.00」。
        var amount: String

        /// 分类图标（SF Symbol）。
        var symbolName: String

        /// 右上角：「已记一笔」或「记过了，没有重复记」。
        var status: String

        /// 左上角的 App 名，例如「芽豆账本」。
        var appName: String

        /// 是不是同一张截图又拍了一次（没有重复记）：红对勾换成分类图标，右上角不标红。
        var isDuplicate: Bool

        /// 点一下要弹小票的流水。
        var transactionID: UUID
    }
}
