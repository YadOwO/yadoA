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

/// 正在翻走的一页：翻之前给旧的一页拍的照片。
///
/// 翻的是照片，不是列表本身：列表跟着立体旋转时，系统排版会在它转到侧面时算出无效的位置，直接闪退。
struct SmallLedgerTurningPage: Identifiable {
    /// 每翻一次换一个，接连翻时动画从头播。
    let id = UUID()

    /// 旧的一页的样子，铺满整页（含导航栏后面）。
    let image: UIImage
}

/// 给首页拍照用：记住首页铺满的那块区域。
@MainActor
final class SmallLedgerPageCamera {
    /// 铺在首页最底下的空视图，大小和位置就是要拍的范围。
    fileprivate weak var anchor: UIView?

    /// 拍下现在这一页；页面不在屏幕上时返回 `nil`，直接换页、不播动画。
    ///
    /// 只拍首页自己，盖在上面的导航栏和弹层不在里面。
    func capture() -> SmallLedgerTurningPage? {
        guard let anchor, anchor.window != nil, let page = anchor.enclosingViewController?.view else { return nil }
        let area = anchor.convert(anchor.bounds, to: page)
        guard area.width > 0, area.height > 0 else { return nil }
        let image = UIGraphicsImageRenderer(bounds: area).image { _ in
            page.drawHierarchy(in: page.bounds, afterScreenUpdates: false)
        }
        return SmallLedgerTurningPage(image: image)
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

/// 垫在首页最底下、看不见的一层，告诉 `SmallLedgerPageCamera` 拍哪一块。
struct SmallLedgerPageAnchor: UIViewRepresentable {
    /// 要告诉的相机。
    let camera: SmallLedgerPageCamera

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        camera.anchor = view
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        camera.anchor = uiView
    }
}

/// 翻页：旧的一页绕着左边翻过去，露出底下新的一页；打开「减少动态效果」时只淡出。
struct SmallLedgerPageTurnView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 要翻走的一页。
    let page: SmallLedgerTurningPage

    /// 翻完了，把这一页收走。
    let onFinish: () -> Void

    /// 翻了多少，0 是没翻，1 是翻过去了。
    @State private var progress: Double = 0

    /// 影子的浓淡：翻过四分之一时到最深；减少动态效果时没有影子。
    private var shadowOpacity: Double { reduceMotion ? 0 : min(progress * 4, 1) }

    /// 绕左边转过的角度；减少动态效果时不转。
    private var turnDegrees: Double { reduceMotion ? 0 : -100 * progress }

    /// 整页的不透明度：只有减少动态效果时才淡出。
    private var pageOpacity: Double { reduceMotion ? 1 - progress : 1 }

    var body: some View {
        Image(uiImage: page.image)
            .resizable()
            .overlay {
                // 翻起来的一侧有一点影子
                LinearGradient(
                    colors: [.clear, Color.primary.opacity(0.13)], startPoint: .center, endPoint: .trailing
                )
                .opacity(shadowOpacity)
            }
            .rotation3DEffect(
                .degrees(turnDegrees), axis: (x: 0, y: 1, z: 0), anchor: .leading, perspective: 0.35
            )
            .opacity(pageOpacity)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .easeInOut(duration: 0.55)) {
                    progress = 1
                } completion: {
                    onFinish()
                }
            }
    }
}

/// 首页跟着外面的请求翻本子：公告「去看看」、在别的设备上改名或删除、要看的一笔在另一本里。
struct SmallLedgerHomeRequests: ViewModifier {
    /// 语音记账共享状态；卡片上点选的流水不在眼前这本里时，先翻过去。
    @Environment(VoiceBookkeepingState.self) private var voice

    /// 小组件、截图提示上点了一笔：不在眼前这本里时，先翻到它所在的那本。
    @State private var widgetRouter = WidgetLaunchRouter.shared

    /// 从账本里查到的、现在翻开的那本；在日常或那本已经不在时为 `nil`。
    let openLedger: SmallLedgerShelf.OpenLedger?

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
            .onChange(of: widgetRouter.pendingQuickEdit, initial: true) { _, id in
                if let id { onReveal(id) }
            }
            .onChange(of: voice.pendingLocate, initial: true) { _, change in
                if let change { onReveal(change.transactionID) }
            }
    }
}
