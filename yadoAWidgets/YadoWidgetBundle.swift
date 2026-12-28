import SwiftUI
import WidgetKit

/// 芽豆资产的小组件扩展：桌面和锁屏小组件，加控制中心按钮。
///
/// 小组件只读 App 写在 App Group 里的摘要（`WidgetSnapshot`），不碰账本数据库；点了都是打开 App 再做事。
@main
struct YadoWidgetBundle: WidgetBundle {
    var body: some Widget {
        SpeakWidget()
        MonthWidget()
        QuickEntryWidget()
        BudgetWidget()
        VoiceEntryControl()
        NewEntryControl()
        ScreenshotResultActivityWidget()
    }
}
