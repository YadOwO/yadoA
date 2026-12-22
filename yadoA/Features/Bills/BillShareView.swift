import SwiftUI
import UIKit

/// 月度报告的分享页：上面是做好的图，下面两个开关决定图上写什么，点「分享」弹出系统分享面板。
///
/// 只用系统分享面板，不接第三方 SDK。金额默认不写，每次打开都回到默认，免得上次开着这次误发出去。
struct BillShareView: View {
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss

    /// 图上的文字和豆子。
    let content: BillShareContent

    /// 摆好的豆子，打开后在后台算好。
    @State private var beans: [BillJarLayout.Bean] = []

    /// 是否标出最大的一颗。
    @State private var marksLargest = true

    /// 是否写金额。
    @State private var showsAmounts = false

    /// 导出好、正要分享的图；不为空时弹出系统分享面板。
    @State private var exportedImage: BillShareExport?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 28) {
                    preview
                    options
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .frame(maxWidth: 480)
                .frame(maxWidth: .infinity)
            }
            .paperPage()
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button(AccountLocalization.string("bill.share.title", locale: locale), action: export)
                    .buttonStyle(OnboardingPrimaryButtonStyle())
                    .disabled(beans.isEmpty)
                    .accessibilityIdentifier("bill-share-button")
                    .ledgerBottomBar()
            }
            .navigationTitle(AccountLocalization.string("bill.share.title", locale: locale))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AccountLocalization.string("common.close", locale: locale), systemImage: "xmark") { dismiss() }
                        .accessibilityIdentifier("bill-share-close")
                }
            }
        }
        .presentationSizing(.form)
        .task { await layoutBeans() }
        .sheet(item: $exportedImage) { export in
            DataExportShareSheet(image: export.image)
                .presentationDetents([.medium, .large])
        }
    }

    /// 按当前开关画的图。
    private var shareImage: BillShareImage {
        BillShareImage(content: content, beans: beans, marksLargest: marksLargest, showsAmounts: showsAmounts)
    }

    /// 缩小显示的图，和导出的是同一个视图。
    private var preview: some View {
        GeometryReader { proxy in
            shareImage
                .scaleEffect(proxy.size.width / BillShareImage.size.width, anchor: .topLeading)
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
        .aspectRatio(BillShareImage.size.width / BillShareImage.size.height, contentMode: .fit)
        .frame(maxWidth: 300)
        .clipped()
        .shadow(color: .black.opacity(0.14), radius: 11, y: 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(content.accessibilityText(marksLargest: marksLargest, showsAmounts: showsAmounts))
        .accessibilityAddTraits(.isImage)
        .accessibilityIdentifier("bill-share-preview")
    }

    /// 两个开关。
    private var options: some View {
        LedgerCard(seed: 83) {
            Toggle(AccountLocalization.string("bill.share.option.largest", locale: locale), isOn: $marksLargest)
                .ledgerCardRow()
                .accessibilityIdentifier("bill-share-option-largest")
            Toggle(AccountLocalization.string("bill.share.option.amounts", locale: locale), isOn: $showsAmounts)
                .ledgerCardRow()
                .accessibilityIdentifier("bill-share-option-amounts")
        }
    }

    /// 在后台摆好豆子。
    private func layoutBeans() async {
        guard beans.isEmpty else { return }
        let source = content.beans
        let largestID = content.largestID
        let seed = UInt64(content.id)
        beans = await Task.detached(priority: .userInitiated) {
            BillJarLayout.pack(source, largestID: largestID, seed: seed)
        }.value
    }

    /// 按 3 倍导出成 1080×1440 的图，再弹出系统分享面板。
    private func export() {
        let renderer = ImageRenderer(content: shareImage)
        renderer.scale = 3
        renderer.isOpaque = true
        guard let image = renderer.uiImage else { return }
        exportedImage = BillShareExport(image: image)
    }
}

/// 导出好的一张分享图。
private struct BillShareExport: Identifiable {
    /// 每次导出都是新的一张。
    let id = UUID()

    /// 1080×1440 的图。
    let image: UIImage
}
