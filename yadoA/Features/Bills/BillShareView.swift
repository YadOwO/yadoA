import SwiftUI
import UIKit

/// 月度报告和豆架上一罐的分享页：上面是做好的图，下面两个开关决定图上写什么，点「分享」弹出系统分享面板。
///
/// 只用系统分享面板，不接第三方 SDK。金额默认不写，每次打开都回到默认，免得上次开着这次误发出去。
struct BillShareView: View {
    @Environment(\.locale) private var locale
    @Environment(\.dismiss) private var dismiss

    /// 图上的文字和豆子。
    let content: BillShareContent

    /// 结余为负的豆子用什么颜色。
    @AppStorage(AmountColorConvention.storageKey) private var convention: AmountColorConvention = .regionDefault()

    /// 摆好的豆子，打开后在后台算好。
    @State private var beans: [BillJarLayout.Bean] = []

    /// 是否标出最大的一颗。
    @State private var marksLargest = true

    /// 是否写金额。
    @State private var showsAmounts = false

    /// 导出好、正要分享的图；不为空时弹出系统分享面板。
    @State private var exportedImage: BillShareExport?

    /// 存进相册后的轻提示；发给别的 App 时由那个 App 自己说。
    @State private var toast: AppToast?

    /// 本页打开期间是否真正存好或发出过图；关掉本页时才判断要不要请用户评分。
    @State private var hasShared = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 28) {
                    preview
                    // 特别版的图不写金额、不标最大的一颗，没有可选的
                    if content.sealedEdition == nil {
                        options
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .frame(maxWidth: 480)
                .frame(maxWidth: .infinity)
            }
            .appToast($toast)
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
        .onDisappear {
            guard hasShared else { return }
            hasShared = false
            ReviewPromptStore.shared.recordShare()
        }
        .sheet(item: $exportedImage) { export in
            DataExportShareSheet(image: export.image) { activityType in
                if activityType == .saveToCameraRoll {
                    AppHaptics.play(.success)
                    toast = .success(AccountLocalization.string("bill.share.saved", locale: locale))
                }
                // 愿意分享出去，是请用户评分的好时候；先记下，本页关掉时再判断
                hasShared = true
            }
                .presentationDetents([.medium, .large])
        }
    }

    /// 按当前开关画的图。
    private var shareImage: BillShareImage {
        BillShareImage(
            content: content,
            beans: beans,
            marksLargest: marksLargest,
            showsAmounts: showsAmounts,
            convention: convention
        )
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

    /// 两个开关；豆子都一样大时没有最大的一颗可标。
    private var options: some View {
        LedgerCard(seed: 83) {
            if content.peak != nil {
                Toggle(AccountLocalization.string("bill.share.option.largest", locale: locale), isOn: $marksLargest)
                    .ledgerCardRow()
                    .accessibilityIdentifier("bill-share-option-largest")
            }
            Toggle(AccountLocalization.string("bill.share.option.amounts", locale: locale), isOn: $showsAmounts)
                .ledgerCardRow()
                .accessibilityIdentifier("bill-share-option-amounts")
        }
    }

    /// 取摆好的豆子；从豆架点进来时已经摆过，直接拿。
    private func layoutBeans() async {
        beans = await BeanJarPileCache.shared.beans(for: content.pile)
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
