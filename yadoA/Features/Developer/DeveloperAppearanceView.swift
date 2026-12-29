#if DEBUG
import SwiftUI

/// 「开发 › 外观」：不改日期就让圣诞装饰一直显示或一直不显示（见 `ChristmasSeason`），以及尚未接入正式流程的线条头像选择原型。
struct DeveloperAppearanceView: View {
    @Environment(\.locale) private var locale
    /// 圣诞装饰的手动指定（`ChristmasSeason.DebugOverride`）；没存表示按日期。
    @AppStorage(ChristmasSeason.debugOverrideStorageKey) private var christmasOverride: String?

    /// 是否正在打开线条头像选择页（原型，尚未接入修改资料）。
    @State private var isPickingLineAvatar = false

    /// 线条头像选择页最近一次选中的头像 ID，只在本页显示，不保存。
    @State private var pickedLineAvatarID: String?

    var body: some View {
        Form {
            christmasSection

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

    /// 圣诞装饰：按日期（12/13–1/15）、一直显示或一直不显示，不用改手机日期就能看两种样子。
    private var christmasSection: some View {
        Section {
            Picker(
                text("developer.christmas.override"),
                selection: Binding(
                    get: { christmasOverride.flatMap(ChristmasSeason.DebugOverride.init(rawValue:)) },
                    set: { christmasOverride = $0?.rawValue }
                )
            ) {
                Text(text("developer.christmas.followDate")).tag(ChristmasSeason.DebugOverride?.none)
                Text(text("developer.christmas.shown")).tag(ChristmasSeason.DebugOverride?.some(.shown))
                Text(text("developer.christmas.hidden")).tag(ChristmasSeason.DebugOverride?.some(.hidden))
            }
            .accessibilityIdentifier("developer-christmas-override")
        } header: {
            Text(text("developer.section.christmas"))
        } footer: {
            Text(text("developer.christmas.footer"))
        }
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
#endif
