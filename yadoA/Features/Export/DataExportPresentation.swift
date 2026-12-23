import SwiftUI
import UIKit

/// 导出流程的统一界面：确认弹窗、失败提示和系统分享面板。
///
/// 账户管理页和设置页的导出入口、账户页的备份提醒卡片共用它，保证确认文案、重试和分享行为一致。
struct DataExportPresentation: ViewModifier {
    @Environment(\.locale) private var locale

    /// 被呈现界面所属的导出流程。
    @ObservedObject var flow: DataExportFlow

    /// 是否正在显示导出确认弹窗；由触发导出的按钮置为 `true`。
    @Binding var isPresentingConfirmation: Bool

    /// 准备备份文件期间是否在入口行右侧转圈；自己在按钮里转圈的入口（备份提醒卡片）传 `false`。
    var showsProgress = true

    /// 备份真正存好或发出、分享面板收起后调用。
    var onExported: () -> Void = {}

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .trailing) {
                // 几万条流水时准备备份要一两秒，期间在行尾转圈
                if showsProgress, flow.isPreparing {
                    ProgressView()
                        .padding(.trailing, 20)
                }
            }
            .alert(
                AccountLocalization.string(
                    "account.management.export.warning.title",
                    locale: locale
                ),
                isPresented: $isPresentingConfirmation
            ) {
                Button(
                    AccountLocalization.string(
                        "account.management.export.title",
                        locale: locale
                    )
                ) {
                    flow.startExport()
                }
                .accessibilityIdentifier("account-management-export-confirm")

                Button(
                    AccountLocalization.string("common.cancel", locale: locale),
                    role: .cancel
                ) {}
                .accessibilityIdentifier("account-management-export-cancel")
            } message: {
                Text(
                    AccountLocalization.string(
                        "account.management.export.warning.message",
                        locale: locale
                    )
                )
            }
            .alert(
                AccountLocalization.string("account.management.export.error", locale: locale),
                isPresented: failurePresented
            ) {
                Button(AccountLocalization.string("common.retry", locale: locale)) {
                    flow.retry()
                }

                Button(
                    AccountLocalization.string("common.close", locale: locale),
                    role: .cancel
                ) {
                    flow.dismissFailure()
                }
            }
            .sheet(item: shareItemBinding, onDismiss: {
                if flow.finishSharing() { onExported() }
            }) { item in
                DataExportShareSheet(url: item.url) {
                    if flow.markShareCompleted() { onExported() }
                }
            }
    }

    /// 将状态机中的失败状态转换为系统 Alert 的布尔绑定。
    private var failurePresented: Binding<Bool> {
        Binding(
            get: { flow.failure != nil },
            set: { isPresented in
                if !isPresented {
                    flow.dismissFailure()
                }
            }
        )
    }

    /// 将状态机中的分享 URL 转换为 `.sheet(item:)` 所需的可选绑定。
    private var shareItemBinding: Binding<DataExportShareItem?> {
        Binding(
            get: { flow.shareItem },
            set: { _ in }
        )
    }
}

extension View {
    /// 给触发导出的视图挂上统一的确认弹窗、失败提示和分享面板。
    ///
    /// - Parameters:
    ///   - flow: 这个入口持有的导出流程。
    ///   - isPresentingConfirmation: 是否显示导出确认弹窗。
    ///   - showsProgress: 准备备份文件期间是否在行尾转圈。
    ///   - onExported: 备份真正存好或发出、分享面板收起后调用，例如弹一条轻提示。
    func dataExportPresentation(
        flow: DataExportFlow,
        isPresentingConfirmation: Binding<Bool>,
        showsProgress: Bool = true,
        onExported: @escaping () -> Void = {}
    ) -> some View {
        modifier(
            DataExportPresentation(
                flow: flow,
                isPresentingConfirmation: isPresentingConfirmation,
                showsProgress: showsProgress,
                onExported: onExported
            )
        )
    }
}

/// 以系统 UIKit 分享面板呈现备份文件或一张图，支持保存到 Files、相册或分享给其他目标。
///
/// 账本打不开时的阻断页（`LocalDataBootstrapView`）也用它分享原始账本文件的 zip；月度报告用它分享图片。
struct DataExportShareSheet: UIViewControllerRepresentable {
    /// 要分享的内容：文件地址或图片。
    private let items: [Any]

    /// 用户真正存好或发出时调用，参数是选了哪一项；点了取消或在文件选择器里取消不会调用。
    private let onCompleted: (UIActivity.ActivityType?) -> Void

    /// 分享一个已生成的文件。
    ///
    /// - Parameters:
    ///   - url: 文件地址。
    ///   - onCompleted: 真正存好或发出后调用。
    init(url: URL, onCompleted: @escaping () -> Void) {
        items = [url]
        self.onCompleted = { _ in onCompleted() }
    }

    /// 分享一张图片。
    ///
    /// - Parameters:
    ///   - image: 已导出的图片；「存储图像」需要 `NSPhotoLibraryAddUsageDescription`。
    ///   - onCompleted: 真正存好或发出后调用，参数是选了哪一项，例如「存储图像」。
    init(image: UIImage, onCompleted: @escaping (UIActivity.ActivityType?) -> Void) {
        items = [image]
        self.onCompleted = onCompleted
    }

    /// 创建系统分享面板，并在系统报告「已完成」时通知调用方。
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(
            activityItems: items,
            applicationActivities: nil
        )
        let onCompleted = onCompleted
        controller.completionWithItemsHandler = { activityType, completed, _, _ in
            guard completed else { return }
            Task { @MainActor in onCompleted(activityType) }
        }
        return controller
    }

    /// 分享面板无须在 SwiftUI 状态变化时更新内容。
    func updateUIViewController(
        _ uiViewController: UIActivityViewController,
        context: Context
    ) {}
}
