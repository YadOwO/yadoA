import SwiftUI
import UIKit

/// 首页左上角的小本子：点开「多账本」；翻开着小账本时底下垂一条红书签。
struct SmallLedgerShelfButton: View {
    @Environment(\.locale) private var locale

    /// 翻开的那本的名字；在日常时为 `nil`。
    let openLedgerName: String?

    /// 点开那一层。
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            // 不用 `Label`：导航栏只取它的图标，叠在上面的书签会被丢掉
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: "book.closed")
                SmallLedgerRibbon()
                    .fill(Color(.ledgerRed))
                    .frame(width: 4, height: 9)
                    .offset(x: -2, y: 5)
                    .opacity(openLedgerName == nil ? 0 : 1)
            }
        }
        .accessibilityLabel(AccountLocalization.string("smallLedger.title", locale: locale))
        .accessibilityValue(openLedgerName ?? AccountLocalization.string("smallLedger.daily", locale: locale))
        .accessibilityIdentifier("home-small-ledgers")
    }
}

extension EnvironmentValues {
    /// 各小账本的名字，首页明细把它写在分类后面；没建过小账本时是空的。
    @Entry var smallLedgerNames: [UUID: String] = [:]
}

/// 往哪边翻：日常在最前，小账本先建的在前。
enum SmallLedgerTurnDirection {
    /// 去后面的一本：旧的一页绕左边翻走，露出新的一页。
    case forward

    /// 去前面的一本：前面那页从左边翻回来，盖住现在这页。
    case backward

    /// 两本之间该往哪边翻。
    ///
    /// - Parameters:
    ///   - from: 现在翻开的；`nil` 是日常。
    ///   - to: 要去的；`nil` 是日常。
    ///   - order: 全部小账本，先建的在前。刚建好的、刚删掉的可能不在里面，都算在最后。
    init(from: UUID?, to: UUID?, order: [UUID]) {
        func position(_ id: UUID?) -> Int {
            guard let id else { return -1 }
            return order.firstIndex(of: id) ?? order.count
        }
        self = position(to) < position(from) ? .backward : .forward
    }
}

/// 给首页翻页：旧的一页、新的一页各拍一张照片，在首页上面临时盖一层来翻，翻完就拿掉。
///
/// 翻的是照片，不是列表本身：列表跟着立体旋转时，系统排版会在它转到侧面时算出无效的位置，直接闪退。
/// 盖的这一层和首页的视图并排放，不在首页里面：往回翻时要在它盖着的时候拍新的一页，放在里面会把它自己也拍进去。
/// 导航栏和底部的标签栏在更上面，不跟着翻。
@MainActor
final class SmallLedgerPageTurner {
    /// 打开「减少动态效果」时淡出用多久。
    private static let fadeDuration: TimeInterval = 0.2

    /// 换了页以后等多久再拍新的一页，让列表先排好；这段时间旧的一页盖着，看不出来。
    private static let settleDelay: Duration = .milliseconds(60)

    /// 铺在首页最底下的空视图，大小和位置就是要拍的范围。
    fileprivate weak var anchor: UIView?

    /// 正盖在首页上的一层；没在翻时为空。
    private weak var stage: UIView?

    /// 翻到另一页；页面不在屏幕上时直接换，不播动画。
    ///
    /// - Parameters:
    ///   - direction: 往哪边翻。
    ///   - switchPage: 真正换掉首页内容的动作，一定会执行一次。
    func turn(_ direction: SmallLedgerTurnDirection, switchPage: () -> Void) {
        // 上一次还没翻完又翻：先收掉，从现在的样子重新翻
        stage?.removeFromSuperview()
        guard let anchor, anchor.window != nil, let page = anchor.enclosingViewController?.view,
              let host = page.superview, let oldPage = Self.picture(of: page, anchor: anchor, afterUpdates: false)
        else {
            switchPage()
            return
        }
        let stage = UIView(frame: anchor.convert(anchor.bounds, to: host))
        stage.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        stage.clipsToBounds = true
        stage.isUserInteractionEnabled = false
        stage.accessibilityElementsHidden = true
        host.insertSubview(stage, aboveSubview: page)
        self.stage = stage
        let oldLeaf = SmallLedgerLeafView(image: oldPage, frame: stage.bounds)
        stage.addSubview(oldLeaf)
        switchPage()

        if UIAccessibility.isReduceMotionEnabled {
            fadeOut(stage)
            return
        }
        switch direction {
        case .forward:
            oldLeaf.turn(.forward) { [weak stage] in stage?.removeFromSuperview() }
        case .backward:
            Task { [weak self, weak stage, weak page, weak anchor] in
                try? await Task.sleep(for: Self.settleDelay)
                guard let self, let stage, stage.superview != nil else { return }
                guard let page, let anchor, anchor.window != nil,
                      let newPage = Self.picture(of: page, anchor: anchor, afterUpdates: true)
                else {
                    fadeOut(stage)
                    return
                }
                let newLeaf = SmallLedgerLeafView(image: newPage, frame: stage.bounds)
                stage.addSubview(newLeaf)
                newLeaf.turn(.backward) { [weak stage] in stage?.removeFromSuperview() }
            }
        }
    }

    /// 让盖着的一层淡出。
    private func fadeOut(_ stage: UIView) {
        UIView.animate(withDuration: Self.fadeDuration) {
            stage.alpha = 0
        } completion: { _ in
            stage.removeFromSuperview()
        }
    }

    /// 拍下首页现在的样子，铺满整页（含导航栏后面）；只拍首页自己，导航栏和弹层不在里面。
    ///
    /// - Parameters:
    ///   - page: 首页的视图。
    ///   - anchor: 标出拍哪一块的空视图。
    ///   - afterUpdates: 是否等刚换的内容画好再拍。
    private static func picture(of page: UIView, anchor: UIView, afterUpdates: Bool) -> UIImage? {
        let area = anchor.convert(anchor.bounds, to: page)
        guard area.width > 0, area.height > 0 else { return nil }
        return UIGraphicsImageRenderer(bounds: area).image { _ in
            page.drawHierarchy(in: page.bounds, afterScreenUpdates: afterUpdates)
        }
    }
}

/// 翻页时的一页纸：绕左边立起来、翻出屏幕，或者反过来；带着自己的明暗和落在下面那页上的影子。
private final class SmallLedgerLeafView: UIView {
    /// 立起来的最大角度：按下面的透视，转到这里外沿刚好离开屏幕左边；再大就是空转，看着像卡住。
    private static let fullAngle = -CGFloat.pi * 80 / 180

    /// 眼睛离纸面多远，按页宽算；越小透视越强。
    private static let eyeDistance: CGFloat = 2.6

    /// 翻走：慢慢掀起来，越翻越快，离开屏幕前收一点。
    private static let leavingCurve = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.7, 0.9)

    /// 翻走用多久。
    private static let leavingDuration: TimeInterval = 0.6

    /// 翻回来：从左边稳稳进来，快贴上时放慢、轻轻落下。
    private static let returningCurve = CAMediaTimingFunction(controlPoints: 0.3, 0.1, 0.3, 1)

    /// 翻回来用多久；落下那一段要看得清，比翻走长一点。
    private static let returningDuration: TimeInterval = 0.72

    /// 落在下面那页上的影子：纸平放时最深，翻走以后没有。
    private let castShadow = UIView()

    /// 转动的那张纸。
    private let leaf = UIView()

    /// 纸自己背光的一面，越往外沿越暗。
    private let shade = CAGradientLayer()

    init(image: UIImage, frame: CGRect) {
        super.init(frame: frame)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        castShadow.frame = bounds
        castShadow.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        castShadow.backgroundColor = .black
        castShadow.alpha = 0
        addSubview(castShadow)

        var perspective = CATransform3DIdentity
        perspective.m34 = -1 / (Self.eyeDistance * max(bounds.width, 1))
        layer.sublayerTransform = perspective

        leaf.layer.anchorPoint = CGPoint(x: 0, y: 0.5)
        leaf.frame = bounds
        leaf.layer.shadowPath = CGPath(rect: bounds, transform: nil)
        leaf.layer.shadowColor = UIColor.black.cgColor
        leaf.layer.shadowRadius = 14
        leaf.layer.shadowOffset = .zero
        let picture = UIImageView(image: image)
        picture.frame = leaf.bounds
        leaf.addSubview(picture)
        shade.frame = leaf.bounds
        shade.colors = [UIColor.black.withAlphaComponent(0.04).cgColor, UIColor.black.withAlphaComponent(0.3).cgColor]
        shade.startPoint = CGPoint(x: 0, y: 0.5)
        shade.endPoint = CGPoint(x: 1, y: 0.5)
        shade.opacity = 0
        leaf.layer.addSublayer(shade)
        addSubview(leaf)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("不从 nib 创建") }

    /// 翻这一页。
    ///
    /// - Parameters:
    ///   - direction: 往前是把平放的这页翻出屏幕，往回是从屏幕外翻回来放平。
    ///   - completion: 翻完了。
    func turn(_ direction: SmallLedgerTurnDirection, completion: @escaping () -> Void) {
        let isLeaving = direction == .forward
        // 0 是平放，1 是翻出屏幕
        let start: CGFloat = isLeaving ? 0 : 1
        let end: CGFloat = isLeaving ? 1 : 0
        CATransaction.begin()
        CATransaction.setAnimationDuration(isLeaving ? Self.leavingDuration : Self.returningDuration)
        CATransaction.setAnimationTimingFunction(isLeaving ? Self.leavingCurve : Self.returningCurve)
        CATransaction.setCompletionBlock(completion)
        animate(leaf.layer, "transform.rotation.y", from: start * Self.fullAngle, to: end * Self.fullAngle)
        animate(shade, "opacity", from: start, to: end)
        // 平放着的一页没有影子，一翻起来就有
        animate(leaf.layer, "shadowOpacity", from: start * 0.35, to: end * 0.35)
        animate(castShadow.layer, "opacity", from: (1 - start) * 0.22, to: (1 - end) * 0.22)
        CATransaction.commit()
    }

    /// 播一个属性，播完停在终点。
    private func animate(_ layer: CALayer, _ keyPath: String, from start: CGFloat, to end: CGFloat) {
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = start
        animation.toValue = end
        layer.setValue(end, forKeyPath: keyPath)
        layer.add(animation, forKey: keyPath)
    }
}

private extension UIView {
    /// 沿响应链往上找到的第一个控制器。
    var enclosingViewController: UIViewController? {
        var responder = next
        while let current = responder {
            if let controller = current as? UIViewController { return controller }
            responder = current.next
        }
        return nil
    }
}

/// 垫在首页最底下、看不见的一层，告诉 `SmallLedgerPageTurner` 翻哪一块。
struct SmallLedgerPageAnchor: UIViewRepresentable {
    /// 要告诉的那个。
    let turner: SmallLedgerPageTurner

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        turner.anchor = view
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        turner.anchor = uiView
    }
}

/// 首页跟着外面的变化走：公告「去看看」、在别的设备上改名或删除、要看的一笔在另一本里、「默认记到这本」到期了。
struct SmallLedgerHomeRequests: ViewModifier {
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase

    /// 语音记账共享状态；卡片上点选的流水不在眼前这本里时，先翻过去。
    @Environment(VoiceBookkeepingState.self) private var voice

    /// 小组件、截图提示上点了一笔：不在眼前这本里时，先翻到它所在的那本。
    @State private var widgetRouter = WidgetLaunchRouter.shared

    /// 从账本里查到的、现在翻开的那本；在日常或那本已经不在时为 `nil`。
    let openLedger: SmallLedgerShelf.OpenLedger?

    /// 现在有的全部小账本。
    let ledgers: [SmallLedgerShelf.OpenLedger]

    /// 记着翻开哪本的地方。
    let shelf: SmallLedgerShelf

    /// 是否打开「多账本」。
    @Binding var isShelfPresented: Bool

    /// 让一笔流水出现在眼前，参数是流水 UUID。
    let onReveal: (UUID) -> Void

    func body(content: Content) -> some View {
        content
            // 公告「去看看」打开多账本
            .onChange(of: shelf.isPresentationRequested, initial: true) { _, isRequested in
                guard isRequested else { return }
                shelf.isPresentationRequested = false
                isShelfPresented = true
            }
            // 翻开的那本在别的设备上改了名就跟着改，删了就回到日常
            .onChange(of: openLedger, initial: true) { _, ledger in
                shelf.open(ledger)
            }
            // 「默认记到这本」的那本同样跟着改名、跟着关掉
            .onChange(of: ledgers, initial: true) { _, ledgers in
                shelf.refreshDefault(from: ledgers)
            }
            // 过了结束那天，第一次回到首页时说一声，免得奇怪截图怎么又进了日常
            .task(id: scenePhase) {
                guard scenePhase == .active, (try? await Task.sleep(for: .milliseconds(600))) != nil,
                      let ledger = shelf.takeEndedDefault()
                else { return }
                AppToastCenter.shared.show(.info(
                    AccountLocalization.formatted("smallLedger.default.ended", value: ledger.name, locale: locale)
                ))
            }
            .onChange(of: widgetRouter.pendingQuickEdit, initial: true) { _, id in
                if let id { onReveal(id) }
            }
            .onChange(of: voice.pendingLocate, initial: true) { _, change in
                if let change { onReveal(change.transactionID) }
            }
    }
}
