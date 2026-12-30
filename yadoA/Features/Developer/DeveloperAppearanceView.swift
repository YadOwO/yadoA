#if DEBUG
import SwiftUI

/// 「开发 › 外观」：不改后台就能看各个皮肤的样子（见 `AppSkin`），以及尚未接入正式流程的线条头像选择原型。
struct DeveloperAppearanceView: View {
    @Environment(\.locale) private var locale
    /// 皮肤的手动指定（`AppSkinDebugOverride`）；没存表示听后台的。
    @AppStorage(AppSkinDebugOverride.storageKey) private var skinOverride: String?

    /// 是否正在打开线条头像选择页（原型，尚未接入修改资料）。
    @State private var isPickingLineAvatar = false

    /// 线条头像选择页最近一次选中的头像 ID，只在本页显示，不保存。
    @State private var pickedLineAvatarID: String?

    var body: some View {
        Form {
            skinSection

            Section(text("developer.section.lineAvatar")) {
                Button(text("developer.lineAvatar.open")) {
                    isPickingLineAvatar = true
                }
                .accessibilityIdentifier("developer-line-avatar")

                DeveloperInfoRow(titleKey: "developer.lineAvatar.selected", value: pickedLineAvatarID ?? "—")

                // 全部预制头像的静态效果，方便对照浅色、深色外观检查设计
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 60), spacing: 12)], spacing: 12) {
                    ForEach(LineAvatarCatalog.presets) { preset in
                        LineAvatarView(preset: preset, size: 60)
                    }
                }
                .padding(.vertical, 8)
            }
        }
        .developerPage("developer.page.appearance")
        .sheet(isPresented: $isPickingLineAvatar) {
            LineAvatarPickerView { preset in
                pickedLineAvatarID = preset.id
                isPickingLineAvatar = false
            }
        }
    }

    /// 皮肤：听后台的、一直不显示，或固定用某一个，不用去后台改就能看各种样子。
    private var skinSection: some View {
        Section {
            Picker(text("developer.skin.override"), selection: $skinOverride) {
                Text(text("developer.skin.followServer")).tag(String?.none)
                Text(text("developer.skin.hidden")).tag(String?.some(AppSkinDebugOverride.hidden))
                ForEach(AppSkin.allCases, id: \.rawValue) { skin in
                    Text(text(titleKey(of: skin))).tag(String?.some(skin.rawValue))
                }
            }
            .accessibilityIdentifier("developer-skin-override")

            DeveloperInfoRow(titleKey: "developer.skin.server", value: serverSummary)
        } header: {
            Text(text("developer.section.skin"))
        } footer: {
            Text(text("developer.skin.footer"))
        }
    }

    /// 上次从后台问到的设置：代号和最后一天；没问到过或后台没选时是短横。
    private var serverSummary: String {
        let setting = AppSkinStore.shared.setting
        let parts = [setting?.skin, setting?.lastDay].compactMap { $0 }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    /// 皮肤名字的文案键。
    private func titleKey(of skin: AppSkin) -> String {
        switch skin {
        case .christmas: "developer.skin.christmas"
        case .newYear2027: "developer.skin.newYear2027"
        }
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
#endif
