import Foundation
import Testing
import UIKit
@testable import yadoA

/// 首页按住月份弹出的小卡：摆在哪、手指落在哪一行、松手选中哪个。
@Suite("按住月份换月")
@MainActor
struct HomeMonthMenuTests {
    private static let container = CGRect(x: 0, y: 100, width: 390, height: 600)
    private static let title = CGRect(x: 130, y: 56, width: 130, height: 44)
    private static let months = (0 ..< 6).map { HomeMonth(year: 2026, month: 12 - $0)! }

    // MARK: - 摆在哪

    @Test("小卡贴着标题下面居中，标题靠边时不出屏幕，放不下时少列几个月")
    func layoutFollowsTitle() {
        let layout = makeLayout()
        #expect(abs(layout.frame.midX - Self.title.midX) < 0.01)
        #expect(layout.frame.minY == 104)
        #expect(layout.monthCount == 6)
        #expect(layout.frame.height == layout.rowTop(6) + 46 + HomeMonthMenuLayout.verticalInset)

        let atEdge = makeLayout(title: CGRect(x: 330, y: 56, width: 60, height: 44))
        #expect(abs(atEdge.frame.maxX - 378) < 0.01)

        let short = makeLayout(container: CGRect(x: 0, y: 100, width: 390, height: 260))
        #expect(short.monthCount == 3)
        #expect(short.frame.maxY <= 348)

        // 还没量到标题时放在页面顶部居中
        let unmeasured = makeLayout(title: .zero)
        #expect(abs(unmeasured.frame.midX - Self.container.midX) < 0.01)
        #expect(unmeasured.frame.minY == 104)
    }

    @Test("手指落在哪一行：横着偏一点也算，上下出去不算，横线那一截不留空")
    func findsRowUnderFinger() {
        let layout = makeLayout()
        /// 从小卡左上角算起的一点。
        func row(_ y: CGFloat, dx: CGFloat = 60) -> Int? {
            layout.rowIndex(at: CGPoint(x: layout.frame.minX + dx, y: layout.frame.minY + y))
        }
        #expect(row(-1) == nil)
        #expect(row(1) == 0)
        #expect(row(layout.rowTop(1) + 20) == 1)
        #expect(row(layout.rowTop(5) + 45) == 5)
        #expect(row(layout.rowTop(6) - 10) == 5)
        #expect(row(layout.rowTop(6) - 2) == 6)
        #expect(row(layout.frame.height - 1) == 6)
        #expect(row(layout.frame.height + 1) == nil)
        #expect(row(30, dx: -39) == 0)
        #expect(row(30, dx: -41) == nil)
    }

    // MARK: - 打开和选

    @Test("一路滑下来松手就选中；没挪过就松手，小卡留着再点")
    func picksOnRelease() throws {
        let menu = makeOpenMenu()
        let layout = try #require(menu.layout)
        #expect(menu.items.count == 7)

        menu.release(at: nil)
        #expect(menu.isOpen)
        #expect(menu.pickedItem == nil)

        menu.slide(to: center(of: 1, in: layout))
        #expect(menu.focusedIndex == 1)
        menu.release(at: center(of: 2, in: layout))
        #expect(menu.pickedItem == .month(Self.months[2]))
        // 对钩正在写，这时再碰不会换成别的
        menu.pick(at: 0)
        #expect(menu.pickedItem == .month(Self.months[2]))
    }

    @Test("滑出小卡再松手不选，小卡留着；「其他月份」选了马上收起")
    func releasingOutsideKeepsMenu() throws {
        let menu = makeOpenMenu()
        let layout = try #require(menu.layout)
        menu.slide(to: center(of: 3, in: layout))
        menu.release(at: CGPoint(x: layout.frame.midX, y: layout.frame.maxY + 80))
        #expect(menu.focusedIndex == nil)
        #expect(menu.pickedItem == nil)
        #expect(menu.isOpen)

        menu.pick(at: 6)
        #expect(menu.pickedItem == .other)
        #expect(!menu.isOpen)
    }

    @Test("再次打开时从头来；页面大小变了就收起")
    func reopensClean() {
        let menu = makeOpenMenu()
        menu.pick(at: 6)
        menu.open(months: Self.months)
        #expect(menu.isOpen)
        #expect(menu.pickedItem == nil)
        #expect(menu.focusedIndex == nil)

        menu.containerDidChange(to: Self.container)
        #expect(menu.isOpen)
        menu.containerDidChange(to: Self.container.insetBy(dx: 20, dy: 0))
        #expect(!menu.isOpen)
    }

    // MARK: - 手势

    @Test("没按够时间就松手是点一下")
    func quickReleaseIsTap() {
        let probe = Probe()
        let touch = FakeTouch(CGPoint(x: 200, y: 78))
        probe.recognizer.touchesBegan([touch], with: UIEvent())
        touch.point.x += 6
        probe.recognizer.touchesMoved([touch], with: UIEvent())
        probe.recognizer.touchesEnded([touch], with: UIEvent())
        probe.recognizer.reset()
        let expected: [HoldAndSlideRecognizer.Event] = [.pressed, .tapped]
        #expect(probe.events == expected)
    }

    @Test("按住以后抖一下不算滑，挪开了才报位置，松手带上最后的位置")
    func holdThenSlide() {
        let probe = Probe()
        let touch = FakeTouch(CGPoint(x: 200, y: 78))
        probe.recognizer.touchesBegan([touch], with: UIEvent())
        probe.recognizer.completeHold()
        touch.point.y = 86
        probe.recognizer.touchesMoved([touch], with: UIEvent())
        touch.point.y = 140
        probe.recognizer.touchesMoved([touch], with: UIEvent())
        touch.point.y = 150
        probe.recognizer.touchesEnded([touch], with: UIEvent())
        let expected: [HoldAndSlideRecognizer.Event] = [
            .pressed, .held, .slid(CGPoint(x: 200, y: 140)), .released(CGPoint(x: 200, y: 150))
        ]
        #expect(probe.events == expected)
    }

    @Test("按住以后一直没挪就松手，不带位置")
    func holdWithoutSliding() {
        let probe = Probe()
        let touch = FakeTouch(CGPoint(x: 200, y: 78))
        probe.recognizer.touchesBegan([touch], with: UIEvent())
        probe.recognizer.completeHold()
        probe.recognizer.touchesEnded([touch], with: UIEvent())
        let expected: [HoldAndSlideRecognizer.Event] = [.pressed, .held, .released(nil)]
        #expect(probe.events == expected)
    }

    @Test("还没弹出就滑走、被系统打断都只作废一次，之后按够时间也不弹")
    func leavingEarlyCancels() {
        let probe = Probe()
        let touch = FakeTouch(CGPoint(x: 200, y: 78))
        probe.recognizer.touchesBegan([touch], with: UIEvent())
        touch.point.x += 20
        probe.recognizer.touchesMoved([touch], with: UIEvent())
        probe.recognizer.completeHold()
        probe.recognizer.touchesEnded([touch], with: UIEvent())
        probe.recognizer.reset()
        let expected: [HoldAndSlideRecognizer.Event] = [.pressed, .cancelled]
        #expect(probe.events == expected)
    }

    // MARK: - 夹具

    private func makeLayout(container: CGRect = Self.container, title: CGRect = Self.title) -> HomeMonthMenuLayout {
        HomeMonthMenuLayout(container: container, title: title, rowHeight: 46, maxMonthCount: 6)
    }

    /// 已经打开的小卡。
    private func makeOpenMenu() -> HomeMonthMenu {
        let menu = HomeMonthMenu()
        menu.containerDidChange(to: Self.container)
        menu.titleFrame = Self.title
        menu.open(months: Self.months)
        return menu
    }

    /// 某一行的中间，窗口坐标。
    private func center(of index: Int, in layout: HomeMonthMenuLayout) -> CGPoint {
        CGPoint(x: layout.frame.midX, y: layout.frame.minY + layout.rowTop(index) + layout.rowHeight / 2)
    }
}

/// 记下识别器依次回调了什么。
@MainActor
private final class Probe {
    let recognizer = HoldAndSlideRecognizer()
    private(set) var events: [HoldAndSlideRecognizer.Event] = []

    init() {
        recognizer.onEvent = { [unowned self] in events.append($0) }
    }
}

/// 位置由测试指定的触摸。
private final class FakeTouch: UITouch {
    var point: CGPoint

    init(_ point: CGPoint) {
        self.point = point
        super.init()
    }

    override func location(in view: UIView?) -> CGPoint {
        point
    }
}
