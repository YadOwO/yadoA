import CoreGraphics
import Foundation
import ImageIO

/// 付款页是哪个钱包 App 的。
nonisolated enum ScreenshotWallet: String, Equatable, Sendable {
    case wechat
    case alipay

    /// 对应的账户模板。
    var templateID: String {
        switch self {
        case .wechat: "virtualAccount.wechat"
        case .alipay: "virtualAccount.alipay"
        }
    }

    /// 页面没写付款方式时，按这个名字记住用户给这个钱包选的账户。
    var methodName: String {
        switch self {
        case .wechat: "微信"
        case .alipay: "支付宝"
        }
    }

    /// 按 `methodName` 找回是哪个钱包；不是微信、支付宝的名字时为 nil。
    init?(methodName: String) {
        guard let wallet = [Self.wechat, .alipay].first(where: { $0.methodName == methodName }) else { return nil }
        self = wallet
    }

    /// 一个账户是不是这个钱包：按模板认，自己起名的虚拟账户（「微信零钱」）按名字认。
    func isAccount(_ candidate: ScreenshotAccountCandidate) -> Bool {
        candidate.templateID == templateID
            || (candidate.templateID?.hasPrefix("virtualAccount.") == true && candidate.name.contains(methodName))
    }

    /// 这个钱包的账户；没有，或有好几个分不清时为 nil。
    func accountID(in candidates: [ScreenshotAccountCandidate]) -> UUID? {
        let exact = candidates.filter { $0.templateID == templateID }
        let matches = exact.isEmpty ? candidates.filter { isAccount($0) } : exact
        return matches.count == 1 ? matches[0].id : nil
    }

    /// 一个账户是不是对家钱包的，在这个钱包里付的钱不会从那里出；花呗算支付宝的，分付算微信的。
    func excludes(_ candidate: ScreenshotAccountCandidate) -> Bool {
        switch self {
        case .wechat: Self.alipay.isAccount(candidate) || candidate.templateID == "creditCard.huabei"
        case .alipay: Self.wechat.isAccount(candidate) || candidate.templateID == "creditCard.fenfu"
        }
    }
}

/// 认微信、支付宝的付款页：页面上常常不写 App 的名字，要看颜色，或只有它才写的字。
///
/// - 微信付款成功：「支付成功」和它左边的气泡标志是微信绿（#07C160），底是白的或深色的；
/// - 微信转账：「某某已收款」正上方的圆形标志是微信绿；还没收款的写着「将退还给你」「提醒对方收款」；
/// - 支付宝：整块蓝底（#1677FF）上白色的「支付成功」。
///
/// 只认这两种品牌色，范围收得很窄（`ScreenshotRules.WalletColors`）：别的 App 也有绿色、蓝色的成功页，拿不准时返回 nil。
nonisolated enum ScreenshotWalletDetector {
    /// 看一张截图是哪个钱包的付款页。
    ///
    /// - Parameters:
    ///   - data: 快捷指令传来的原始图片。
    ///   - lines: 这张图的文字识别结果，用来找「支付成功」「已收款」在哪里。
    /// - Returns: 认出的钱包；没有这些字样、颜色对不上或图片读不出来时为 nil。
    static func detect(_ data: Data, lines: [ScreenshotTextLine]) async -> ScreenshotWallet? {
        let colors = ScreenshotRulesStore.current.wallet
        /// 写着其中一个字样的最上面那行。
        func top(_ words: [String]) -> ScreenshotTextLine? {
            lines.filter { line in words.contains { line.text.contains($0) } }.min { $0.minY < $1.minY }
        }
        if top(colors.wechatWords) != nil { return .wechat }
        let beside = top(colors.markers)
        guard let status = beside ?? top(colors.iconMarkers) else { return nil }
        let isIconAbove = beside == nil
        return await Task.detached(priority: .userInitiated) {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
            else { return nil }
            return detect(image, status: status, isIconAbove: isIconAbove, colors: colors)
        }.value
    }

    /// 在标志那一块里数颜色：「支付成功」的标志在它左边，连字一起数；「某某已收款」的在它正上方，隔着几行字的高度。
    static func detect(
        _ image: CGImage,
        status: ScreenshotTextLine,
        isIconAbove: Bool = false,
        colors: ScreenshotRules.WalletColors
    ) -> ScreenshotWallet? {
        let width = Double(image.width)
        let height = Double(image.height)
        let lineHeight = status.height * height
        // 文字识别有时把标志也框进来、有时没有，统一往左多取两个字高
        let area = (isIconAbove ? CGRect(
            x: status.midX * width - lineHeight * 3,
            y: status.minY * height - lineHeight * 7,
            width: lineHeight * 6,
            height: lineHeight * 6
        ) : CGRect(
            x: status.minX * width - lineHeight * 2,
            y: status.minY * height - lineHeight * 0.3,
            width: status.width * width + lineHeight * 2.3,
            height: lineHeight * 1.6
        )).integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !area.isEmpty, let cropped = image.cropping(to: area),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: cropped.width, height: cropped.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              )
        else { return nil }
        // iPhone 的截图是 Display P3，画进 sRGB 再比颜色
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: cropped.width, height: cropped.height))
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }

        var green = 0
        var blue = 0
        var other = 0
        for row in 0..<cropped.height {
            for column in 0..<cropped.width {
                let offset = row * context.bytesPerRow + column * 4
                switch brand(red: pixels[offset], green: pixels[offset + 1], blue: pixels[offset + 2], colors: colors) {
                case .wechat: green += 1
                case .alipay: blue += 1
                case .other: other += 1
                case .plain: break
                }
            }
        }
        let total = Double(cropped.width * cropped.height)
        if Double(blue) / total >= colors.alipayShare { return .alipay }
        if Double(green) / total >= colors.wechatShare,
           Double(green) / Double(green + blue + other) >= colors.wechatPurity { return .wechat }
        return nil
    }

    /// 一个像素的颜色归哪类。
    nonisolated enum PixelKind: Equatable, Sendable {
        /// 微信绿。
        case wechat
        /// 支付宝蓝。
        case alipay
        /// 别的颜色。
        case other
        /// 黑白灰，或太淡、太暗看不出颜色。
        case plain
    }

    /// 按色相、饱和度、亮度给一个像素分类。
    static func brand(red: UInt8, green: UInt8, blue: UInt8, colors: ScreenshotRules.WalletColors) -> PixelKind {
        let r = Double(red) / 255
        let g = Double(green) / 255
        let b = Double(blue) / 255
        let high = max(r, g, b)
        let delta = high - min(r, g, b)
        guard high >= 0.35, delta / high >= 0.55 else { return .plain }
        func isIn(_ range: [Double], _ hue: Double) -> Bool { range[0] <= hue && hue <= range[1] }
        if high == g, isIn(colors.wechatHue, 60 * ((b - r) / delta + 2)) { return .wechat }
        if high == b, high >= 0.85, delta / high >= 0.8, isIn(colors.alipayHue, 60 * ((r - g) / delta + 4)) { return .alipay }
        return .other
    }
}
