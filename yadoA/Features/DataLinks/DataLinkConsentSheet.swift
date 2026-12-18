import SwiftUI

/// 授权芽豆有物联动前弹出的小卡：一句话说清读什么、不读什么、怎么取消，用户同意后才调 hub 授权。
///
/// 和 AI 记账说明同一种样子（`LightConsentPrompt` 贴底小弹层）。
/// 点「同意并授权」后等授权完成：进行中按钮转圈、两个按钮都不能点，成功就关闭，失败在小字里留一行错误；
/// 点「暂不」或向下滑关掉都等同于不授权。弹层只继承挂载点外面的环境，所以联动状态显式传入。
struct DataLinkConsentSheet: View {
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss

    /// 联动状态；点同意后用它授权。
    let store: DataLinkStore

    /// 正在授权：按钮禁用并转圈。
    @State private var isGranting = false

    /// 最近一次授权失败的原因；再次点同意时清空。
    @State private var failure: DataLinkAPIError?

    var body: some View {
        LightConsentPrompt(
            title: text("dataLink.consent.title"),
            message: Text(text("dataLink.consent.message")),
            agreeTitle: text("dataLink.consent.agree"),
            declineTitle: text("dataLink.consent.decline"),
            agreeIdentifier: "data-link-consent-agree",
            declineIdentifier: "data-link-consent-decline",
            isBusy: isGranting,
            onAgree: {
                Task { await agree() }
            },
            onDecline: {
                dismiss()
            }
        ) {
            Text(text("dataLink.consent.cancel.body"))
                .fixedSize(horizontal: false, vertical: true)
            if let failure {
                Text(failureMessage(failure))
                    .foregroundStyle(Color(.ledgerRed))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("data-link-consent-error")
            }
        }
        .lightConsentSheet()
        // 授权进行中不允许下滑关闭，免得请求还在路上弹层就没了
        .interactiveDismissDisabled(isGranting)
        // 让弹层自成容器：按钮保留各自的标识，不被弹层这一层的标识盖掉
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("data-link-consent-sheet")
    }

    /// 点同意：调授权，成功就关闭，失败留一行错误。
    private func agree() async {
        guard !isGranting else { return }
        isGranting = true
        failure = nil
        let result = await store.grant()
        isGranting = false
        switch result {
        case .success:
            dismiss()
        case let .failure(error):
            failure = error
        }
    }

    /// 授权失败的提示：来源没打开和被限流单独说明，其余统一请用户稍后重试。
    ///
    /// - Parameter error: 失败原因。
    private func failureMessage(_ error: DataLinkAPIError) -> String {
        switch error {
        case .unavailable:
            text("dataLink.error.unavailable")
        case .upgradeRequired:
            text("dataLink.error.upgradeRequired")
        default:
            text("dataLink.consent.failed")
        }
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

#Preview("授权弹层") {
    DataLinkConsentSheet(
        store: DataLinkStore(api: DataLinkAPI { throw ServiceAuthError.notSignedIn }, currentUserID: { nil })
    )
}
