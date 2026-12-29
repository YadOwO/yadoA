import SwiftUI

/// 列表里金额下面的退款小字，例如「已退 ¥30.00」；首页、搜索结果和账户流水共用。
struct EntryRefundCaption: View {
    /// 已本地化的文字，见 `EntryRefund.summaryText(locale:)`。
    let text: String

    var body: some View {
        Text(text)
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }
}
