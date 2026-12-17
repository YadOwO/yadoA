import SwiftUI

/// 导入弹层里推进去的二级页面。
enum BillImportRoute: Hashable {
    /// 怎么从某个 App 导出账单。
    case exportGuide(BillImportExportSource)

    /// 分类对应。
    case categories

    /// 跳过的行按原因分组。
    case skipped

    /// 没认出的行。
    case failures

    /// 为什么默认不动余额。
    case account
}

/// 「怎么导出账单」里的三个来源。
enum BillImportExportSource: String, Hashable, CaseIterable, Identifiable {
    case wechat
    case alipay
    case other

    var id: String { rawValue }

    /// 名字的文案键。
    var titleKey: String { "bill_import.source.\(rawValue)" }

    /// 导出步骤的文案键，按顺序。
    var stepKeys: [String] {
        let count = self == .other ? 3 : 4
        return (1 ... count).map { "bill_import.guide.\(rawValue).step\($0)" }
    }
}

extension View {
    /// 导入弹层里的手绘框：墨线比表单框略深、圆角大一点，照样稿；虚线框传 `dash`。
    ///
    /// - Parameters:
    ///   - seed: 笔迹种子。
    ///   - cornerRadius: 圆角。
    ///   - opacity: 墨线深浅。
    ///   - lineWidth: 线宽。
    ///   - dash: 虚线的段长和间隔；实线为空。
    func billImportBox(
        seed: UInt64,
        cornerRadius: CGFloat = 20,
        opacity: Double = 0.55,
        lineWidth: CGFloat = 1.15,
        dash: [CGFloat] = []
    ) -> some View {
        background {
            HandDrawnBox(cornerRadius: cornerRadius, seed: seed)
                .stroke(
                    Color.primary.opacity(opacity),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round, dash: dash)
                )
        }
    }
}

/// 框里两行之间的手绘细线。
struct BillImportRule: View {
    /// 笔迹种子。
    let seed: UInt64

    /// 墨线深浅。
    var opacity: Double = 0.16

    var body: some View {
        HandDrawnRule(seed: seed)
            .stroke(Color.primary.opacity(opacity), style: StrokeStyle(lineWidth: 1, lineCap: .round))
            .frame(height: 3)
            .accessibilityHidden(true)
    }
}

/// 落在随手涂出的淡墨色块上的图标。
struct BillImportBlobIcon: View {
    /// SF Symbols 名。
    let systemName: String

    /// 色块的笔迹种子。
    let seed: UInt64

    /// 色块边长。
    var size: CGFloat = 34

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size * 0.44, weight: .medium))
            .foregroundStyle(Color.primary)
            .frame(width: size, height: size)
            .background {
                HandDrawnBlob(seed: seed)
                    .fill(Color.primary.opacity(0.08))
            }
            .accessibilityHidden(true)
    }
}

/// 认文件页每一步前面的记号：做完是红勾，正在做是转圈，还没轮到是一个虚线圈。
struct BillImportStepMarker: View {
    /// 这一步的状态。
    let state: BillImportStepState

    var body: some View {
        Group {
            switch state {
            case .done:
                HandDrawnTick()
                    .frame(width: 20, height: 12)
            case .running:
                ProgressView()
                    .controlSize(.small)
            case .waiting:
                Circle()
                    .stroke(style: StrokeStyle(lineWidth: 1.6, dash: [3, 3]))
                    .foregroundStyle(.tertiary)
                    .frame(width: 16, height: 16)
            }
        }
        .frame(width: 24, height: 24)
        .accessibilityHidden(true)
    }
}

/// 框里能点进去的一行：左边名称，右边一段说明和箭头。
struct BillImportLinkRow<Value: View>: View {
    /// 已本地化的名称。
    let title: String

    /// 右边的说明。
    @ViewBuilder var value: Value

    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 8)
            value
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
            LedgerChevron()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 50)
        .contentShape(Rectangle())
    }
}

/// 页面底下的一段小字说明。
struct BillImportFootnote: View {
    /// 已本地化的说明。
    let text: String

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 框上面的小标题（「怎么导出账单」「最近几笔」）。
struct BillImportSectionHeader: View {
    /// 已本地化的标题。
    let text: String

    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(.leading, 6)
            .padding(.top, 10)
            .accessibilityAddTraits(.isHeader)
    }
}
