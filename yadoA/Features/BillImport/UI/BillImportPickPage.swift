import SwiftUI

/// 选文件页：首屏只有一个虚线框和「选择文件」；能认哪些文件写两行，怎么导出放在下面点开才看。
struct BillImportPickPage: View {
    /// 共用文案和格式。
    let text: BillImportText

    /// 点了「选择文件」。
    let onPick: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                pickBox

                VStack(alignment: .leading, spacing: 10) {
                    supportLine(text.string("bill_import.pick.builtin"), note: text.string("bill_import.pick.builtin.note"))
                    supportLine(text.string("bill_import.pick.other"), note: text.string("bill_import.pick.other.note"))
                }
                .padding(.horizontal, 6)
                .padding(.top, 18)

                BillImportSectionHeader(text: text.string("bill_import.pick.guide.header"))
                    .padding(.top, 12)
                    .padding(.bottom, 8)
                guideBox

                BillImportFootnote(
                    text: text.format("bill_import.pick.footnote", text.count(BillImportLimits.undoRetentionDays))
                )
                .padding(.top, 14)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .readableContentWidth()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bill-import-pick")
    }

    /// 虚线手绘框：文件图标、标题、能选什么、「选择文件」。
    private var pickBox: some View {
        VStack(spacing: 0) {
            BillImportBlobIcon(systemName: "doc.text", seed: 22, size: 58)
                .padding(.bottom, 14)
            Text(text.string("bill_import.pick.title"))
                .font(.system(.title3, weight: .semibold))
                .multilineTextAlignment(.center)
            Text(text.string("bill_import.pick.detail"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 6)
            Button(action: onPick) {
                Text(text.string("bill_import.pick.action"))
                    .padding(.horizontal, 30)
            }
            .buttonStyle(OnboardingPrimaryButtonStyle())
            .fixedSize()
            .padding(.top, 18)
            .accessibilityIdentifier("bill-import-pick-file")
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.top, 30)
        .padding(.bottom, 26)
        .billImportBox(seed: 21, cornerRadius: 26, opacity: 0.5, lineWidth: 1.2, dash: [6, 5])
    }

    /// 「直接认」「AI 帮忙认」那两行：小红勾、能认的文件、后面一句淡色说明。
    private func supportLine(_ title: String, note: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            HandDrawnTick()
                .frame(width: 15, height: 9)
                .accessibilityHidden(true)
            Text(title)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            Text(note)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize()
        }
        .accessibilityElement(children: .combine)
    }

    /// 「怎么导出账单」三行：微信、支付宝、其他记账 App。
    private var guideBox: some View {
        VStack(spacing: 0) {
            ForEach(Array(BillImportExportSource.allCases.enumerated()), id: \.element) { index, source in
                if index > 0 {
                    BillImportRule(seed: 27 &+ UInt64(index))
                        .padding(.horizontal, 16)
                }
                NavigationLink(value: BillImportRoute.exportGuide(source)) {
                    HStack(spacing: 12) {
                        sourceIcon(source)
                        Text(text.string(source.titleKey))
                            .foregroundStyle(.primary)
                        Spacer(minLength: 8)
                        LedgerChevron()
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 52)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("bill-import-guide-\(source.rawValue)")
            }
        }
        .billImportBox(seed: 25)
    }

    /// 来源的小图标：微信、支付宝写一个字，其他记账 App 是表格图标。
    @ViewBuilder
    private func sourceIcon(_ source: BillImportExportSource) -> some View {
        let seed = 26 &+ UInt64(source.rawValue.count)
        switch source {
        case .wechat, .alipay:
            Text(text.string("bill_import.source.\(source.rawValue).initial"))
                .font(.system(size: 14, weight: .semibold, design: .serif))
                .frame(width: 30, height: 30)
                .background {
                    HandDrawnBlob(seed: seed)
                        .fill(Color.primary.opacity(0.08))
                }
                .accessibilityHidden(true)
        case .other:
            BillImportBlobIcon(systemName: "tablecells", seed: seed, size: 30)
        }
    }
}

/// 怎么从某个 App 导出账单：几步编号的说明，最后一句提醒以 App 里的为准。
///
/// 步骤写的是大致路径，各 App 改版后可能不同；文案需要真机核对（见 `docs/rules/bill-import-rules.md`）。
struct BillImportExportGuidePage: View {
    /// 共用文案和格式。
    let text: BillImportText

    /// 哪个来源。
    let source: BillImportExportSource

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(source.stepKeys.enumerated()), id: \.element) { index, key in
                        if index > 0 {
                            BillImportRule(seed: 300 &+ UInt64(index))
                                .padding(.horizontal, 16)
                        }
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(text.count(index + 1))
                                .font(.system(.body, design: .serif, weight: .semibold))
                                .frame(width: 22, alignment: .leading)
                                .accessibilityHidden(true)
                            Text(text.string(key))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .billImportBox(seed: 301)

                BillImportFootnote(text: text.string("bill_import.guide.note"))
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .readableContentWidth()
        .paperPage()
        .navigationTitle(text.string(source.titleKey))
        .navigationBarTitleDisplayMode(.inline)
    }
}
