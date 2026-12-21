import SwiftData
import SwiftUI

/// 「设置 › 数据」里的「导出为 Excel」：会员打开导出弹层，非会员先看会员功能演示。
///
/// 和「导出全部数据」（备份，免费）分开：备份是给 App 自己恢复用的文件，这里导出的是给人看、能在 Excel 里算的表格。
/// 有整体数据操作（恢复、清除、撤销、导入）在进行时这一行不能点。
struct ExcelExportEntryView: View {
    @Environment(\.locale) private var locale
    /// 会员：导出为 Excel 是会员功能，没注入时不锁（预览）。
    @Environment(MembershipStore.self) private var membership: MembershipStore?

    /// 当前应用容器。
    private let container: ModelContainer

    /// 正在进行的导出；非 nil 时弹出导出弹层。
    @State private var flow: ExcelExportFlow?

    /// 是否打开会员功能演示（非会员点入口时）。
    @State private var isPresentingFeaturePreview = false

    /// 使用当前应用容器创建入口。
    init(container: ModelContainer) {
        self.container = container
    }

    /// 导出对当前用户是否锁着。
    private var isLocked: Bool {
        !(membership?.isMember ?? true)
    }

    var body: some View {
        Button {
            open()
        } label: {
            Label {
                HStack(spacing: 8) {
                    Text(AccountLocalization.string("excel_export.entry.title", locale: locale))
                    if isLocked {
                        MembershipBadge()
                    }
                }
            } icon: {
                Image(systemName: "tablecells")
            }
        }
        .disabled(DataOperationActivity.shared.isRunning)
        .accessibilityIdentifier("settings-excel-export")
        .sheet(item: $flow) { flow in
            ExcelExportSheet(flow: flow)
        }
        .membershipFeaturePreview(.excelExport, isPresented: $isPresentingFeaturePreview)
    }

    /// 点了入口：会员新开一个导出流程，非会员打开功能演示。
    private func open() {
        guard !isLocked else {
            isPresentingFeaturePreview = true
            return
        }
        flow = ExcelExportFlow(service: ExcelExportService(container: container))
    }
}
