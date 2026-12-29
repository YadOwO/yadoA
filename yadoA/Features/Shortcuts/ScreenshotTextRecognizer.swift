import Foundation
import ImageIO
import Vision

/// 截图里认出的一段文字和它的位置。
///
/// 坐标按图片宽高归一化到 0–1，原点在左上角（Vision 给的原点在左下角，转换时翻过来）。
nonisolated struct ScreenshotTextLine: Equatable, Sendable {
    /// 认出的文字。
    var text: String

    /// 左边。
    var minX: Double

    /// 上边。
    var minY: Double

    /// 宽度。
    var width: Double

    /// 高度，大致就是字号；金额通常是页面上最大的字。
    var height: Double

    /// 主金额放大再认一遍，两遍认的数不一样：不能当真。
    var isAmountDisputed = false

    var maxX: Double { minX + width }
    var maxY: Double { minY + height }
    var midX: Double { minX + width / 2 }
    var midY: Double { minY + height / 2 }
}

/// 用系统自带的文字识别读截图，不联网、不花点数，截图不出手机。
nonisolated enum ScreenshotTextRecognizer {
    /// 识别的语言：简体中文为主，商家名、卡号里常夹英文和数字。
    static let languages = ["zh-Hans", "en-US"]

    /// 在后台线程读出截图里的文字。
    ///
    /// - Parameter data: 快捷指令传来的原始图片。
    /// - Returns: 认出的各段文字，顺序不保证；不是能读的图片或识别出错时为 nil。
    static func recognize(_ data: Data) async -> [ScreenshotTextLine]? {
        await Task.detached(priority: .userInitiated) {
            recognizeNow(data)
        }.value
    }

    /// 在当前线程同步识别；识别要几百毫秒，不要在主线程调用。
    private static func recognizeNow(_ data: Data) -> [ScreenshotTextLine]? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = languages
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        var lines = (request.results ?? []).compactMap { observation -> ScreenshotTextLine? in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let box = observation.boundingBox
            return ScreenshotTextLine(
                text: candidate.string,
                minX: Double(box.minX),
                minY: Double(1 - box.maxY),
                width: Double(box.width),
                height: Double(box.height)
            )
        }
        for index in lines.indices where lines[index].text.contains(where: isRare) {
            if let text = commonReading(of: lines[index], in: image) { lines[index].text = text }
        }
        if let hero = ScreenshotReceiptParser.heroLine(in: lines), let index = lines.firstIndex(of: hero) {
            lines[index].isAmountDisputed = !isAmountConfirmed(hero, in: image)
        }
        return lines
    }

    /// 把主金额那一块放大再认一遍，看数是不是一样；金额记错一位比多花一次 AI 严重得多。
    private static func isAmountConfirmed(_ hero: ScreenshotTextLine, in image: CGImage) -> Bool {
        guard let expected = ScreenshotReceiptParser.parsedAmount(hero.text)?.value else { return false }
        let texts = enlargedTexts(of: hero, in: image)
        // 货币符号有时单独成一段，合起来再读一次
        return (texts + [texts.joined()]).contains { ScreenshotReceiptParser.parsedAmount($0)?.value == expected }
    }

    /// 是不是店名、人名里几乎不会用的生僻字（扩展汉字）：系统识别整页时偶尔把常用字认成它，「早餐店」会认成「早䬸店」。
    private static func isRare(_ character: Character) -> Bool {
        character.unicodeScalars.contains { (0x3400...0x4DBF).contains($0.value) || (0x20000...0x3FFFF).contains($0.value) }
    }

    /// 认出了生僻字的一行，放大再认一遍；只有生僻字换成了常用字、别的字都没变时才用，否则为 nil。
    private static func commonReading(of line: ScreenshotTextLine, in image: CGImage) -> String? {
        let texts = enlargedTexts(of: line, in: image)
        guard texts.count == 1, texts[0].count == line.text.count, !texts[0].contains(where: isRare),
              zip(line.text, texts[0]).allSatisfy({ isRare($0) || $0 == $1 })
        else { return nil }
        return texts[0]
    }

    /// 把一段字单独裁出来、放大，再认一遍。
    private static func enlargedTexts(of line: ScreenshotTextLine, in image: CGImage) -> [String] {
        let width = Double(image.width)
        let height = Double(image.height)
        let area = CGRect(
            x: (line.minX - line.height * 0.3) * width,
            y: (line.minY - line.height * 0.3) * height,
            width: line.width * width + line.height * 0.6 * width,
            height: line.height * 1.6 * height
        ).integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard let cropped = image.cropping(to: area),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: cropped.width * 2, height: cropped.height * 2, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              )
        else { return [] }
        context.interpolationQuality = .high
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: context.width, height: context.height))
        guard let enlarged = context.makeImage() else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = languages
        request.usesLanguageCorrection = false
        guard (try? VNImageRequestHandler(cgImage: enlarged, orientation: .up, options: [:]).perform([request])) != nil
        else { return [] }
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    }
}
