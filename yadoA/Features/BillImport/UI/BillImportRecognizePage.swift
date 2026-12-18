import SwiftUI

/// 认文件页：上面是文件小票（文件名、几行几列），下面四步一步步打勾：读出文件、认格式、照对照表转换、核对。
///
/// 内置格式写「认出来了：支付宝账单」；AI 写的对照表翻成白话放在框里，最下面说明 AI 只看了开头几十行。
struct BillImportRecognizePage: View {
    /// 共用文案和格式。
    let text: BillImportText

    /// 进度。
    let progress: BillImportProgress

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                fileSlip

                VStack(alignment: .leading, spacing: 18) {
                    stepRow(state: progress.read, title: text.string("bill_import.step.read"))
                    recognizeStep
                    stepRow(state: progress.convert, title: text.string("bill_import.step.convert"))
                    stepRow(state: progress.check, title: text.string("bill_import.step.check"))
                }
                .padding(.horizontal, 6)
                .padding(.top, 22)

                if progress.source == .ai {
                    BillImportFootnote(text: text.format("bill_import.recognize.footnote", sampleRows))
                        .padding(.top, 26)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .readableContentWidth()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bill-import-recognize")
    }

    /// 发给 AI 的最前面几行，排好的数字。
    private var sampleRows: String {
        text.count(BillImportLimits.sampleRows)
    }

    /// 文件小票：表格图标、文件名、几行几列。
    private var fileSlip: some View {
        HStack(spacing: 12) {
            BillImportBlobIcon(systemName: "tablecells", seed: 32, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(progress.fileName)
                    .font(.body.weight(.medium))
                    .lineLimit(2)
                    .truncationMode(.middle)
                if let rows = progress.rowCount, let columns = progress.columnCount {
                    Text(text.format("bill_import.file.size", text.count(rows), text.count(columns)))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .billImportBox(seed: 31)
        .accessibilityElement(children: .combine)
    }

    /// 认格式这一步：内置格式写认出了什么；AI 写的带上对照表的白话。
    private var recognizeStep: some View {
        HStack(alignment: .top, spacing: 14) {
            BillImportStepMarker(state: progress.recognize)
            VStack(alignment: .leading, spacing: 8) {
                stepTitle(recognizeTitle, state: progress.recognize)
                if progress.source == .ai, progress.recognize == .done, !progress.recipeLines.isEmpty {
                    recipeBox
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    /// 认格式这一步的标题。
    private var recognizeTitle: String {
        switch progress.source {
        case let .builtIn(format):
            return text.format("bill_import.step.recognize.builtin", text.formatName(format))
        case .ai:
            let key = progress.recognize == .done
                ? "bill_import.step.recognize.ai.done"
                : "bill_import.step.recognize.ai.running"
            return text.format(key, sampleRows)
        case nil:
            return text.string("bill_import.step.recognize.waiting")
        }
    }

    /// 对照表白话框：每行一句，淡铅笔线框住。
    private var recipeBox: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(progress.recipeLines.enumerated()), id: \.offset) { _, line in
                Text(text.recipeLine(line))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .billImportBox(seed: 35, cornerRadius: 14, opacity: 0.35, lineWidth: 1)
    }

    /// 普通的一步：记号加标题。
    private func stepRow(state: BillImportStepState, title: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            BillImportStepMarker(state: state)
            stepTitle(title, state: state)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    /// 一步的标题：还没轮到的淡一些。
    private func stepTitle(_ title: String, state: BillImportStepState) -> some View {
        let style: HierarchicalShapeStyle = state == .waiting ? .tertiary : .primary
        return Text(title)
            .font(.body.weight(.medium))
            .foregroundStyle(style)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 1)
    }
}
