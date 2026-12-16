import AppIntents
import Foundation

// 本文件同时编进主 App 和小组件扩展（yadoAWidgets）：控制中心按钮的动作必须两边都有，
// 系统才会打开 App、在 App 进程里执行 `perform()`。

/// 控制中心、操作按钮上的「说一笔」：打开 App，回到记账页，指一下麦克风。
struct StartVoiceEntryIntent: AppIntent {
    static let title: LocalizedStringResource = "widget.control.voice.title"
    static let description = IntentDescription("widget.control.voice.description")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        WidgetLaunchHandoff.deliver(.voice)
        return .result()
    }
}

/// 控制中心、操作按钮上的「记一笔」：打开 App 的记一笔，键盘弹出。
struct NewEntryIntent: AppIntent {
    static let title: LocalizedStringResource = "widget.control.newEntry.title"
    static let description = IntentDescription("widget.control.newEntry.description")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        WidgetLaunchHandoff.deliver(.newEntry(categoryKey: nil))
        return .result()
    }
}

/// 把控制中心按钮要去的地方交给 App。
enum WidgetLaunchHandoff {
    /// 在 App 进程里直接交给路由；在小组件进程里先记到 App Group，App 回到前台时取走。
    ///
    /// - Parameter link: 要去的地方。
    @MainActor
    static func deliver(_ link: WidgetLink) {
        #if WIDGET_EXTENSION
        WidgetPendingLink.save(link)
        #else
        WidgetLaunchRouter.shared.receive(link)
        #endif
    }
}
