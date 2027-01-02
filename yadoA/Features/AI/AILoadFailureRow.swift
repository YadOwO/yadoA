import SwiftUI

/// 从服务端取内容失败时的一行：左边说明，右边重试按钮；App 版本过低（426）时只提示需要更新，不给重试（重试必然失败）。
struct AILoadFailureRow: View {
    @Environment(\.locale) private var locale

    /// 说明的本地化 key。
    let messageKey: String

    /// 失败原因。
    let failure: AIBillingAPIError?

    /// 是否正在重试；这时按钮不能点。
    let isLoading: Bool

    /// 重试按钮的自动化标识。
    let retryIdentifier: String

    /// 重试。
    let retry: () async -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(text(failure == .upgradeRequired ? "appUpdate.inline" : messageKey))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if failure != .upgradeRequired {
                Button(text("common.retry")) {
                    Task { await retry() }
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .disabled(isLoading)
                .accessibilityIdentifier(retryIdentifier)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
