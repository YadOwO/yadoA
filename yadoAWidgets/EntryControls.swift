import AppIntents
import SwiftUI
import WidgetKit

/// ⑧ 控制中心、操作按钮、锁屏左右下角的「说一笔」。
struct VoiceEntryControl: ControlWidget {
    /// 控件标识。
    static let kind = "VoiceEntryControl"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: StartVoiceEntryIntent()) {
                Label {
                    Text("widget.control.voice.label")
                } icon: {
                    Image(systemName: "mic")
                }
            }
        }
        .displayName("widget.control.voice.title")
        .description("widget.control.voice.description")
    }
}

/// ⑧ 控制中心、操作按钮、锁屏左右下角的「记一笔」。
struct NewEntryControl: ControlWidget {
    /// 控件标识。
    static let kind = "NewEntryControl"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: NewEntryIntent()) {
                Label {
                    Text("widget.control.newEntry.label")
                } icon: {
                    Image(systemName: "square.and.pencil")
                }
            }
        }
        .displayName("widget.control.newEntry.title")
        .description("widget.control.newEntry.description")
    }
}
