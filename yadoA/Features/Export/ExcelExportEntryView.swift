import SwiftData
import SwiftUI

/// 「设置 › 数据」里的「导出为 Excel」：会员打开导出弹层，非会员先看会员功能演示。
///
/// 和「导出全部数据」（备份，免费）分开：备份是给 App 自己恢复用的文件，这里导出的是给人看、能在 Excel 里算的表格。
/// 有整体数据操作（恢复、清除、撤销、导入）在进行时这一行不能点。
/// 导出完成（分享面板报告完成）后，弹层收起时调用 `onExported`，由所在页面弹轻提示。
struct ExcelExportEntryView: View {
    @Environment(\.locale) private var locale
    /// 会员：导出为 Excel 是会员功能，没注入时不锁（预览）。
    @Environment(MembershipStore.self) private var membership: MembershipStore?

    /// 当前应用容器。
    private let container: ModelContainer

    /// 导出完成、弹层收起后调用。
    private let onExported: () -> Void

    /// 正在进行的导出；非 nil 时弹出导出弹层。
    @State private var flow: ExcelExportFlow?

    /// 是否打开会员功能演示（非会员点入口时）。
    @State private var isPresentingFeaturePreview = false

    /// 这次弹层里导出完成了：弹层收起后再通知页面，轻提示不会被正在下滑的弹层挡住。
    @State private var didExport = false

    /// 每完成一次导出加 1，用来触发成功触感。
    @State private var exportCount = 0

    /// 使用当前应用容器创建入口。
    ///
    /// - Parameters:
    ///   - container: 当前应用容器。
    ///   - onExported: 导出完成、弹层收起后调用，例如弹「已导出」轻提示。
    init(container: ModelContainer, onExported: @escaping () -> Void = {}) {
        self.container = container
        self.onExported = onExported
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
        .sheet(item: $flow, onDismiss: finishExport) { flow in
            ExcelExportSheet(flow: flow) {
                didExport = true
            }
        }
        .appHaptic(.success, trigger: exportCount)
        .membershipFeaturePreview(.excelExport, isPresented: $isPresentingFeaturePreview)
    }

    /// 点了入口：会员新开一个导出流程（并重置导出完成标记），非会员打开功能演示。
    private func open() {
        guard !isLocked else {
            isPresentingFeaturePreview = true
            return
        }
        didExport = false
        flow = ExcelExportFlow(service: ExcelExportService(container: container))
    }

    /// 弹层收起：这次导出完成过就震一下、通知页面弹轻提示；取消或失败后关掉的不提示。
    private func finishExport() {
        guard didExport else { return }
        didExport = false
        exportCount += 1
        onExported()
    }
}
