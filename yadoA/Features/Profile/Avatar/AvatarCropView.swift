import CropViewController
import SwiftUI
import TOCropViewController

/// 换头像时的裁剪页：图片在圆框后面拖动、双指缩放，也可以转 90° 或还原。
///
/// 用开源组件 TOCropViewController（MIT），手感和系统相册的裁剪一致，并适配了 iPad 和 iPhone Duo。
/// 裁剪页始终是深色的，和系统相册一样，不跟随外观切换；全屏盖在修改资料弹层上，由调用方关闭。
/// 圆框只是预览，裁出来的是圆框外接的正方形：头像存成方形 JPEG，显示时再裁圆。
struct AvatarCropView: UIViewControllerRepresentable {
    @Environment(\.locale) private var locale

    /// 要裁剪的图片，方向已摆正（`AvatarImageProcessor.decodeForCropping(_:)`）。
    let image: UIImage

    /// 点了取消。
    let onCancel: () -> Void

    /// 点了完成，带上裁好的方形图片。
    let onCrop: (UIImage) -> Void

    func makeUIViewController(context: Context) -> CropViewController {
        let controller = CropViewController(croppingStyle: .circular, image: image)
        controller.overrideUserInterfaceStyle = .dark
        // 只留一个旋转按钮，头像用不着顺、逆两个方向
        controller.rotateClockwiseButtonHidden = true
        controller.doneButtonTitle = text("common.done")
        controller.cancelButtonTitle = text("common.cancel")
        // 裁剪页始终是深色的，用不随外观变化的纸白；用强调色的话，浅色外观下 iOS 18 的「完成」会是深字压深底
        controller.doneButtonColor = UIColor(resource: .onInkSea)
        controller.cancelButtonColor = UIColor(resource: .onInkSea)

        // iOS 26 起只显示图标，读屏的名称跟着 App 的界面语言走
        controller.toolbar.doneIconButton.accessibilityLabel = text("common.done")
        controller.toolbar.cancelIconButton.accessibilityLabel = text("common.cancel")
        controller.toolbar.rotateCounterclockwiseButton.accessibilityLabel = text("profile.avatar.crop.rotate")
        controller.toolbar.resetButton.accessibilityLabel = text("profile.avatar.crop.reset")

        controller.onDidFinishCancelled = { _ in onCancel() }
        controller.onDidCropToRect = { image, _, _ in onCrop(image) }
        return controller
    }

    func updateUIViewController(_ controller: CropViewController, context: Context) {}

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
