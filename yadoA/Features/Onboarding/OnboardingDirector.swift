import Observation
import SwiftUI
import UIKit

/// 引导舞台当前的版面：由外层量好屏幕后交给剧本，墨线据此画到屏幕边、豆子从屏幕外落下来。
struct OnboardingStageLayout: Equatable {
    /// 舞台左上角在安全区坐标里的位置。
    var origin = CGPoint.zero

    /// 舞台的缩放比例。
    var scale: CGFloat = 1

    /// 屏幕左右边缘在画布坐标里的位置，各多出一截，地面画得出屏幕。
    var ground: ClosedRange<CGFloat> = -14...407

    /// 屏幕上沿之外、豆子落下前待着的高度，画布坐标。
    var dropTop: CGFloat = -280

    /// 用户手里这台设备的样子。
    var device = OnboardingDeviceShape.phone

    /// 安全区坐标里的一块区域，换算到画布坐标。
    ///
    /// - Parameter frame: 安全区坐标里的位置。
    func canvasFrame(for frame: CGRect) -> CGRect {
        CGRect(
            x: (frame.minX - origin.x) / scale,
            y: (frame.minY - origin.y) / scale,
            width: frame.width / scale,
            height: frame.height / scale
        )
    }
}

/// 最后一幕画的设备：和用户手里的这台一致。
///
/// 只用来选一幅插画，不影响任何排版；判断不准时画成普通手机，内容照样成立。
enum OnboardingDeviceShape: Equatable {
    /// 普通 iPhone。
    case phone
    /// 合上的 iPhone Duo。
    case foldClosed
    /// 展开的 iPhone Duo；`isWide` 为横着拿，折痕是竖的。
    case foldOpen(isWide: Bool)
    /// iPad；`isWide` 为横着拿。
    case pad(isWide: Bool)

    /// 按设备类型和整个屏幕的大小判断。
    ///
    /// iPhone Duo 合上、展开都比普通 iPhone 方（宽高比约 0.7，普通 iPhone 不到 0.57），再按短边长短分合上还是展开。
    ///
    /// - Parameters:
    ///   - idiom: 设备类型。
    ///   - screen: 整个屏幕（含安全区）的大小。
    static func detect(idiom: UIUserInterfaceIdiom, screen: CGSize) -> Self {
        let isWide = screen.width > screen.height
        guard idiom != .pad else { return .pad(isWide: isWide) }
        let short = min(screen.width, screen.height), long = max(screen.width, screen.height)
        guard long > 0, short / long > 0.6 else { return .phone }
        return short >= 600 ? .foldOpen(isWide: isWide) : .foldClosed
    }

    /// 轮廓在画布里的位置。
    var frame: CGRect {
        switch self {
        case .phone: CGRect(x: 121, y: -40, width: 151, height: 316)
        case .foldClosed: CGRect(x: 99, y: -24, width: 195, height: 284)
        case .foldOpen(isWide: true): CGRect(x: 36, y: -4, width: 321, height: 226)
        case .foldOpen(isWide: false): CGRect(x: 83.5, y: -45, width: 226, height: 321)
        case .pad(isWide: true): CGRect(x: 33.5, y: -4, width: 326, height: 229)
        case .pad(isWide: false): CGRect(x: 82, y: -46, width: 229, height: 326)
        }
    }

    /// 轮廓的圆角。
    var cornerRadius: CGFloat {
        switch self {
        case .phone: 28
        case .foldClosed: 24
        case .foldOpen: 22
        case .pad: 18
        }
    }

    /// 豆子落在屏幕里的位置和大小；让开账本横线、折痕和分栏线。
    var bean: (center: CGPoint, radius: Double) {
        switch self {
        case .phone, .foldClosed: (CGPoint(x: frame.midX, y: frame.maxY - 46), 12)
        case .foldOpen(isWide: false): (CGPoint(x: frame.midX, y: frame.minY + frame.height * 0.75), 14)
        case .foldOpen(isWide: true): (CGPoint(x: frame.minX + frame.width * 0.75, y: frame.midY), 14)
        case .pad: (CGPoint(x: frame.minX + frame.width * 0.7, y: frame.midY), 14)
        }
    }
}

/// 一年那一幕的示例：每个月花了多少、记了几笔。
enum OnboardingYearSamples {
    /// 每月支出，从一月到十二月。
    static let amounts: [Double] = [3800, 6900, 3600, 3300, 3900, 5200, 3700, 3500, 4100, 7400, 3900, 3100]

    /// 每月记录笔数。
    static let counts = [46, 71, 44, 41, 48, 57, 45, 43, 49, 78, 47, 40]

    /// 纵轴的三个刻度。
    static let axisValues: [Double] = [8000, 4000, 0]

    /// 折线区域在画布里的位置，高度和图表页一致。
    static let plotFrame = CGRect(x: 78, y: 188, width: 268, height: 150)

    /// 趋势卡在画布里的位置。
    static let cardFrame = CGRect(x: 20, y: 42, width: 353, height: 336)

    /// 每月支出换算成 0...1 的高度。
    static var heights: [Double] { amounts.map { $0 / (axisValues.first ?? 1) } }

    /// 示例是哪一年：十二月用今年，其他时候用去年，图上不出现还没到的月份。
    static func year(now: Date = .now, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.year, .month], from: now)
        let year = parts.year ?? 2026
        return parts.month == 12 ? year : year - 1
    }
}

/// 引导的剧本：每一幕什么时候写字、线变成什么、豆子去哪、配哪一下触感。
///
/// 画面上看得见的状态都放在这里，各幕的视图只照着画。剧本由外层的 `task` 播放，换幕时立即取消，
/// 正在淡出的上一幕保持它最后的样子。时间都走 `OnboardingStory` 的故事时间，按住屏幕时一起停。
@MainActor
@Observable
final class OnboardingDirector {
    /// 时间轴：墨线、豆子、暂停。
    let story = OnboardingStory()

    /// 触感。
    @ObservationIgnored let haptics = OnboardingHaptics()

    /// 当前版面。
    @ObservationIgnored var layout = OnboardingStageLayout()

    /// 示例文案的语言和币种。
    @ObservationIgnored var locale = Locale.current
    @ObservationIgnored var currencyCode = "CNY"

    // MARK: 开场

    /// 启动屏上的标志是否已经升到上面。
    private(set) var isMarkRaised = false

    /// 是否开始写产品名。
    private(set) var isNameVisible = false

    /// 是否显示「轻点屏幕，快进」：豆子落定之后一直在。
    private(set) var isHintVisible = false

    // MARK: 说一句

    /// 「按住说话」是否出现。
    private(set) var isMicVisible = false

    /// 豆子是否正按着麦克风。
    private(set) var isListening = false

    /// 语音卡片是否出现。
    private(set) var isVoiceCardVisible = false

    /// 那句话已经出现的字数。
    private(set) var transcriptLength = 0

    /// 正在记的那一段话；为空时整句都是墨色。
    private(set) var activeSegment: Int?

    /// 日期行是否出现。
    private(set) var isDayVisible = false

    /// 示例账本当前的行，最新的在上面。
    private(set) var rows: [HomeOverviewRowPresentation] = []

    /// 各行正在播放的提示。
    private(set) var marks: [UUID: HomeRowMark] = [:]

    /// 结果提示。
    private(set) var summary: String?

    /// 麦克风图标在画布里的位置，由视图排好版后报告；各语言文字长短不同，位置不一样。
    @ObservationIgnored var micCenter = CGPoint(x: 150, y: 522)

    /// 是否停下来问权限：「按住说话」换成了「继续」。
    private(set) var isAskVisible = false

    /// 「继续」按钮在安全区坐标里的位置，由视图排好版后报告；豆子落在它的上沿。
    @ObservationIgnored var askButtonFrame = CGRect(x: 24, y: 669, width: 345, height: 52)

    // MARK: 敲两下

    /// 会员和 Beta 标识是否出现。
    private(set) var isScreenshotBadgeVisible = false

    /// 截图记账演示是否显示、开始放。
    private(set) var isScreenshotDemoActive = false

    // MARK: 一年

    /// 趋势卡的外框是否画出来。
    private(set) var isYearCardVisible = false

    /// 趋势卡里的数字和刻度是否出现。
    private(set) var isYearDetailVisible = false

    // MARK: 这台设备

    /// 设备里的账本横线是否出现。
    private(set) var isDeviceDetailVisible = false

    /// 是否开始写标题。
    private(set) var isDeviceTitleVisible = false

    /// 说明和按钮是否出现。
    private(set) var isDeviceActionVisible = false

    // MARK: 固定的位置

    /// 截图记账演示在画布里的上沿和手机放大的倍数。
    static let screenshotTop: CGFloat = 8
    static let screenshotScale: CGFloat = 1.3

    /// 地面的高度。
    private static let groundY: CGFloat = 326

    /// 豆子在地面上歇着的位置和大小。
    private static let restingBean = (center: CGPoint(x: 292, y: groundY - 16), radius: 15.0)

    /// 「按住说话」的中线高度；变成「继续」时从这里往下挪。
    private static let micY: CGFloat = 522

    /// 日期行下面那条横线。
    private static let dayRule = CGRect(x: 22, y: 38, width: 349, height: 3)

    /// 是否已经放过一幕；第一次放的不是开场时，说明是中途退出后回来。
    @ObservationIgnored private var hasStarted = false

    // MARK: - 播放

    /// 放一幕。
    ///
    /// - Parameter step: 哪一幕。
    /// - Returns: 完整放完时返回 true；中途换幕被取消时返回 false。
    func play(_ step: OnboardingStep) async -> Bool {
        prepare(for: step)
        do {
            switch step {
            case .opening: try await playOpening()
            case .voiceDemo: try await playVoice()
            case .screenshot: try await playScreenshot()
            case .year: try await playYear()
            case .device: try await playDevice()
            case .account: try await playAccount()
            }
            try Task.checkCancellation()
            return true
        } catch {
            return false
        }
    }

    /// 收拾上一幕留下的东西：可能是放到一半被点过去的。
    private func prepare(for step: OnboardingStep) {
        story.pressedMic = nil
        story.leaveYear()
        story.fadeLine(to: 1, duration: 0.25)
        isScreenshotDemoActive = false
        if !hasStarted {
            hasStarted = true
            if step != .opening {
                story.setLine(ground)
                story.placeBean(at: Self.restingBean.center, radius: Self.restingBean.radius)
            }
        }
        if step != .opening {
            isHintVisible = true
        }
    }

    /// 接着启动屏上的 A：标志升上去，写出产品名，画出地面，豆子落下来。
    private func playOpening() async throws {
        let start = OnboardingInkPoint(x: layout.ground.lowerBound, y: Self.groundY, width: 2.6)
        story.setLine(ground.map { _ in start })
        try await story.wait(0.45)
        animate(.spring(duration: 0.9, bounce: 0.12)) { isMarkRaised = true }
        try await story.wait(0.45)
        isNameVisible = true
        story.morph(to: ground, duration: 0.8, stagger: 0)
        try await story.wait(0.35)

        let landings = story.drop(to: Self.restingBean.center, radius: Self.restingBean.radius, from: layout.dropTop)
        if let first = landings.first, let last = landings.last {
            try await story.wait(first)
            haptics.landing(rebound: landings[1] - first)
            try await story.wait(last - first)
        }
        animate(.easeOut(duration: 0.3)) { isHintVisible = true }
        try await story.hold(0.9)
    }

    /// 说一句，就记好了：豆子按住麦克风，线变成声波；说完线收成日期下面的横线，两笔账写上来。
    private func playVoice() async throws {
        isMicVisible = false
        isListening = false
        isVoiceCardVisible = false
        transcriptLength = 0
        activeSegment = nil
        isDayVisible = false
        rows = []
        marks = [:]
        summary = nil
        isAskVisible = false

        animate(.spring(duration: 0.5, bounce: 0.15)) { isMicVisible = true }
        story.morph(to: rule(in: CGRect(x: 44, y: 204.5, width: 305, height: 3), seed: 7, width: 2.4), duration: 0.65)
        // 等「按住说话」排好版，知道麦克风图标在哪
        try await story.wait(0.12)
        let mic = micCenter
        try await story.wait(story.hop(to: mic, radius: 14, height: 40, duration: 0.7))

        // 按下说话
        if !story.isStill { AppHaptics.play(.begin) }
        story.pressedMic = mic
        animate(.spring(duration: 0.4, bounce: 0.15)) {
            isListening = true
            isVoiceCardVisible = true
        }
        let segments = OnboardingSamples.sentenceSegments(locale: locale)
        let total = OnboardingSamples.sentence(segments, locale: locale).count
        if story.isStill {
            transcriptLength = total
        } else {
            let start = story.now, duration = 1.9
            story.speak(duration: duration)
            while transcriptLength < total {
                try await story.wait(0.04)
                transcriptLength = min(total, Int((story.now - start) / (duration - 0.2) * Double(total)))
            }
            try await story.wait(0.2)
        }

        // 松手发送
        if !story.isStill { AppHaptics.play(.commit) }
        story.pressedMic = nil
        animate(.easeOut(duration: 0.2)) { isListening = false }
        story.morph(to: rule(in: Self.dayRule, seed: 71, width: 1.4), duration: 0.65, stagger: 0.2)
        story.hop(to: CGPoint(x: 88, y: 33), radius: 6, height: 30, duration: 0.7, ripple: 3)
        try await story.wait(0.45)
        animate(.spring(duration: 0.45, bounce: 0.15)) { isDayVisible = true }
        try await story.wait(0.3)

        // 两笔依次写上来；对勾由首页的行自己写，写完那一刻震一下
        let samples = [
            OnboardingSamples.lunchRow(locale: locale, currencyCode: currencyCode),
            OnboardingSamples.taxiRow(locale: locale, currencyCode: currencyCode),
        ]
        let interval = 0.55
        for (index, row) in samples.enumerated() {
            activeSegment = index
            animate(.spring(duration: 0.45, bounce: 0.2)) {
                rows.insert(row, at: 0)
                marks[row.id] = HomeRowMark(transactionID: row.id, kind: .added)
            }
            if index == 0 { try await story.wait(interval) }
        }
        try await story.wait(OnboardingSamples.tickLanding - interval)
        if !story.isStill { haptics.tick() }
        try await story.wait(interval)
        if !story.isStill { haptics.tick() }
        activeSegment = nil
        animate(.spring(duration: 0.4, bounce: 0.15)) { summary = voiceSummary }
        try await story.hold(1.7)
    }

    /// 示例那句话的结果提示。
    private var voiceSummary: String {
        VoiceSessionSummary.text(
            forItems: OnboardingSamples.summaryItems(locale: locale, currencyCode: currencyCode),
            locale: locale
        )
    }

    /// 「说一句」放完后停下来问权限：画面留在放完的样子，「按住说话」变成「继续」，豆子跳到按钮上沿等着。
    ///
    /// 演示放到一半被点了快进时，先把画面补成放完的样子。屏幕大小变了（折叠、转动）时重新落一次。
    func playVoiceAsk() async {
        story.pressedMic = nil
        activeSegment = nil
        let samples = [
            OnboardingSamples.taxiRow(locale: locale, currencyCode: currencyCode),
            OnboardingSamples.lunchRow(locale: locale, currencyCode: currencyCode),
        ]
        animate(.spring(duration: 0.45, bounce: 0.15)) {
            isAskVisible = true
            isListening = false
            isVoiceCardVisible = true
            isDayVisible = true
            transcriptLength = OnboardingSamples.sentence(OnboardingSamples.sentenceSegments(locale: locale), locale: locale).count
            summary = voiceSummary
            // 两笔都写上了就不动，免得打断正在写的对勾
            if rows.count < samples.count {
                marks = [:]
                rows = samples
            }
        }
        story.morph(to: rule(in: Self.dayRule, seed: 71, width: 1.4), duration: 0.42, stagger: 0.1)
        do {
            // 等按钮排好版，知道它在哪
            try await story.wait(0.05)
            let perch = askPerch
            try await story.wait(story.hop(to: perch.center, radius: perch.radius, height: 26, duration: 0.62))
            if !story.isStill { haptics.nudge() }
            // 等豆子压扁再弹回来，然后停止逐帧重画
            try await story.wait(0.6)
            story.settle()
        } catch {
            // 问完往下放、或版面变了重新落一次：由后面的剧本接着画
        }
    }

    /// 都同意了：豆子在按钮上跳一下，停一会儿让人看清「可以说话记账了」。
    ///
    /// - Parameter seconds: 停多久；减弱动态效果时也真的停这么久，不然看不到这句话。
    /// - Returns: 完整放完时返回 true；中途被取消时返回 false。
    func playVoiceGranted(holding seconds: Double) async -> Bool {
        haptics.success()
        let perch = askPerch
        story.hop(to: perch.center, radius: perch.radius, height: 34, duration: 0.52)
        do {
            try await story.hold(seconds)
            return true
        } catch {
            return false
        }
    }

    /// 「按住说话」变成「继续」要往下挪多远，画布坐标；两个按钮沿同一段路交替淡入淡出，看起来是一个。
    var askDrop: CGFloat {
        max(layout.canvasFrame(for: askButtonFrame).midY - Self.micY, 0)
    }

    /// 豆子歇在「继续」按钮上沿、靠右的位置和大小。
    private var askPerch: (center: CGPoint, radius: Double) {
        let button = layout.canvasFrame(for: askButtonFrame)
        return (CGPoint(x: button.maxX - 39, y: button.minY - 7), 7)
    }

    /// 敲两下，就记好了：线围成手机，豆子绕到手机背后敲两下，通知落下来。
    private func playScreenshot() async throws {
        isScreenshotBadgeVisible = false
        let outline = ScreenshotBookkeepingDemo
            .phoneOutline(width: OnboardingStageMetrics.size.width, scale: Self.screenshotScale)
            .applying(CGAffineTransform(translationX: 0, y: Self.screenshotTop))
        // 先停在手机右边露半个身子，等会儿才绕到背后
        story.hop(to: CGPoint(x: 350, y: 206), radius: 11, height: 40, duration: 0.8, squash: 0.35)
        try await story.wait(
            story.morph(to: OnboardingInkGeometry.points(along: outline, width: 1.9), duration: 0.9, stagger: 0.35)
        )

        animate(.easeOut(duration: 0.3)) {
            isScreenshotBadgeVisible = true
            isScreenshotDemoActive = true
        }
        // 演示里的手机和线围成的一圈重合，线退场，免得描两遍
        story.fadeLine(to: 0, duration: 0.3)
        // 演示在 1.55 秒敲第一下，豆子正好这时候碰到手机背面
        try await story.wait(1.15)
        story.hop(to: CGPoint(x: 210, y: 206), radius: 11, height: 16, duration: 0.4, squash: 0.35)
        // 演示约 4.1 秒放完
        try await story.wait(3)
        try await story.hold(1.6)
    }

    /// 看见自己的一年：线落成一月的那一点，再一个月一个月长出去。
    private func playYear() async throws {
        isYearCardVisible = false
        isYearDetailVisible = false
        let heights = OnboardingYearSamples.heights, plot = OnboardingYearSamples.plotFrame
        story.plotFrame = plot
        let first = CGPoint(x: plot.minX, y: plot.maxY - plot.height * heights[0])

        animate(.easeInOut(duration: 0.9)) { isYearCardVisible = true }
        let point = OnboardingInkPoint(x: first.x, y: first.y, width: 2)
        story.morph(to: Array(repeating: point, count: OnboardingInkGeometry.segments + 1), duration: 0.7, stagger: 0.1)
        try await story.wait(story.hop(to: first, radius: 6, height: 30, duration: 0.75))
        story.reach(month: 0)
        animate(.easeOut(duration: 0.35)) { isYearDetailVisible = true }
        try await story.wait(0.2)

        let duration = 2.8, last = heights.count - 1
        story.growYear(values: heights, duration: duration)
        if story.isStill {
            story.reach(month: last)
        } else {
            for month in 1...last {
                try await story.wait(duration / Double(last))
                story.reach(month: month)
                haptics.selection()
            }
        }
        story.finishYear()
        try await story.hold(1.7)
    }

    /// 只存在这台设备上：线围成用户手里的设备，豆子落进去，再写标题、说明和按钮。
    ///
    /// 折叠或展开 iPhone Duo、转动 iPad 时重画一遍设备，已经写好的字和按钮不动。
    private func playDevice() async throws {
        let shape = layout.device
        animate(.easeOut(duration: 0.2)) { isDeviceDetailVisible = false }
        let outline = HandDrawnBox(cornerRadius: shape.cornerRadius, seed: 9).path(in: shape.frame)
        if !story.isStill { haptics.pen(duration: 1.1) }
        try await story.wait(
            story.morph(to: OnboardingInkGeometry.points(along: outline, width: 1.9), duration: 1.2, stagger: 0.4)
        )
        isDeviceTitleVisible = true
        animate(.easeOut(duration: 0.4)) { isDeviceDetailVisible = true }
        let bean = shape.bean
        try await story.wait(story.hop(to: bean.center, radius: bean.radius, height: 60, duration: 0.62))
        if !story.isStill { haptics.landing(rebound: nil) }
        isDeviceActionVisible = true
        // 等豆子压扁再弹回来，然后停止逐帧重画
        try await story.wait(0.7)
        story.settle()
    }

    /// 问同步：线放平成地面，豆子歇在上面。
    private func playAccount() async throws {
        story.morph(to: ground, duration: 0.9)
        try await story.wait(
            story.hop(to: Self.restingBean.center, radius: Self.restingBean.radius, height: 60, duration: 0.8, ripple: 6)
        )
        // 等地面颤完，然后停止逐帧重画
        try await story.wait(1.8)
        story.settle()
    }

    // MARK: - 工具

    /// 从屏幕左边画到右边的地面。
    private var ground: [OnboardingInkPoint] {
        rule(
            in: CGRect(
                x: layout.ground.lowerBound, y: Self.groundY - 1.5,
                width: layout.ground.upperBound - layout.ground.lowerBound, height: 3
            ),
            seed: 3, width: 2.6
        )
    }

    /// 一条手绘横线变成墨线的点。
    private func rule(in frame: CGRect, seed: UInt64, width: Double) -> [OnboardingInkPoint] {
        OnboardingInkGeometry.points(along: HandDrawnRule(seed: seed).path(in: frame), width: width)
    }

    /// 带动画改状态；减弱动态效果时直接到位。
    private func animate(_ animation: Animation, _ changes: () -> Void) {
        withAnimation(story.isStill ? nil : animation, changes)
    }
}
