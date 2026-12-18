import SwiftUI

/// 导入账单的会员功能演示：一张账单文件小票，「读出文件」「认出来了：支付宝账单」依次打勾，
/// 下面出预览（能导入 1,236 笔、支出收入合计、核对过），“手指”点「导入 1,236 笔」，按钮换成「导入好了」，循环。
///
/// 各部分一直占着位置，只换透明度，演示弹层的高度不跟着跳。示例金额按账本币种换算取整。
struct BillImportFeatureDemo: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.ledgerCurrencyCode) private var currencyCode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 演示到哪一步：0 正在读，1 认出来了，2 出了预览，3 导入好了。
    @State private var stage = 0

    @State private var tap = FeatureDemoTap()

    /// 示例文件的行数。
    private static let rowCount = 1_284

    /// 示例文件的列数。
    private static let columnCount = 9

    /// 示例能导入的笔数。
    private static let importCount = 1_236

    /// “手指”点的导入按钮。
    private static let importTarget = "bill-import-demo-import"

    var body: some View {
        let text = BillImportText(locale: locale, calendar: calendar, currencyCode: currencyCode)
        FeatureDemoFrame(seed: 57, tap: tap) {
            VStack(alignment: .leading, spacing: 14) {
                fileSlip(text)

                VStack(alignment: .leading, spacing: 8) {
                    stepLine(isDone: stage >= 1, title: text.string("bill_import.step.read"))
                    stepLine(
                        isDone: stage >= 1,
                        title: text.format("bill_import.step.recognize.builtin", text.formatName(.alipay))
                    )
                }
                .padding(.leading, 2)

                summary(text)
                    .opacity(stage >= 2 ? 1 : 0)
                    .offset(y: stage >= 2 || reduceMotion ? 0 : 8)

                importButton(text)
                    .opacity(stage >= 2 ? 1 : 0)
            }
        }
        .task { await play() }
    }

    /// 文件小票：表格图标、文件名、几行几列。
    private func fileSlip(_ text: BillImportText) -> some View {
        HStack(spacing: 10) {
            BillImportBlobIcon(systemName: "tablecells", seed: 32, size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(text.string("bill_import.demo.file"))
                    .font(.subheadline.weight(.medium))
                Text(text.format("bill_import.file.size", text.count(Self.rowCount), text.count(Self.columnCount)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    /// 一步：做完是红勾，没做完是转圈。
    private func stepLine(isDone: Bool, title: String) -> some View {
        let state: BillImportStepState = isDone ? .done : .running
        return HStack(spacing: 10) {
            BillImportStepMarker(state: state)
            Text(title)
                .font(.subheadline)
                .foregroundStyle(isDone ? Color.primary : Color.secondary)
        }
    }

    /// 预览汇总：能导入几笔、支出收入合计、核对过。
    private func summary(_ text: BillImportText) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(text.string("bill_import.preview.count.title"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text(text.count(Self.importCount))
                    .font(.system(.title, design: .serif))
                    .monospacedDigit()
                Text(text.string("bill_import.preview.count.unit"))
                    .font(.subheadline)
            }
            HStack(spacing: 12) {
                amount(text, title: text.string("bill_import.preview.expense"), cny: 86_420)
                amount(text, title: text.string("bill_import.preview.income"), cny: 12_300)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                HandDrawnTick()
                    .frame(width: 15, height: 9)
                Text(text.format("bill_import.check.totals", text.count(Self.rowCount)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .billImportBox(seed: 41, cornerRadius: 16, opacity: 0.5, lineWidth: 1.1)
    }

    /// 支出或收入合计（人民币写好，换成账本币种取整）。
    private func amount(_ text: BillImportText, title: String, cny: Decimal) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(text.money(MembershipFeatureSamples.amount(cny, currencyCode: currencyCode)))
                .font(.system(.subheadline, design: .serif))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 「导入 1,236 笔」，点下去换成红勾加「导入好了」。
    private func importButton(_ text: BillImportText) -> some View {
        ZStack {
            Text(text.format("bill_import.preview.import", text.count(Self.importCount)))
                .opacity(stage >= 3 ? 0 : 1)
            HStack(spacing: 6) {
                HandDrawnTick()
                    .frame(width: 18, height: 11)
                Text(text.string("bill_import.done.title"))
            }
            .opacity(stage >= 3 ? 1 : 0)
        }
        .font(.subheadline.weight(.semibold))
        .onAccentForeground()
        .frame(maxWidth: .infinity, minHeight: 40)
        .background(Capsule().fill(Color.accentColor))
        .featureDemoTapTarget(Self.importTarget)
    }

    /// 一轮：读 → 认出来 → 出预览 → 点导入 → 导入好了，停一会儿从头再来。
    private func play() async {
        guard !reduceMotion else {
            stage = 2
            return
        }
        while !Task.isCancelled {
            guard await featureDemoPause(1.0) else { return }
            withAnimation(.easeOut(duration: 0.25)) { stage = 1 }
            guard await featureDemoPause(0.8) else { return }
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { stage = 2 }
            guard await featureDemoPause(1.8) else { return }
            tap.press(Self.importTarget)
            guard await featureDemoPause(0.2) else { return }
            withAnimation(.easeOut(duration: 0.25)) { stage = 3 }
            guard await featureDemoPause(2.4) else { return }
            withAnimation(.easeOut(duration: 0.3)) { stage = 0 }
        }
    }
}
