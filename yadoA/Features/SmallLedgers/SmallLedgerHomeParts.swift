import SwiftUI

/// 首页左上角的小本子：点开「多账本」；翻开着小账本时底下垂一条红书签。
struct SmallLedgerShelfButton: View {
    @Environment(\.locale) private var locale

    /// 翻开的那本的名字；在日常时为 `nil`。
    let openLedgerName: String?

    /// 点开那一层。
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label {
                Text(AccountLocalization.string("smallLedger.title", locale: locale))
            } icon: {
                Image(systemName: "book.closed")
                    .overlay(alignment: .bottomTrailing) {
                        SmallLedgerRibbon()
                            .fill(Color(.ledgerRed))
                            .frame(width: 4, height: 9)
                            .offset(x: -2, y: 5)
                            .opacity(openLedgerName == nil ? 0 : 1)
                    }
            }
        }
        .accessibilityValue(openLedgerName ?? AccountLocalization.string("smallLedger.daily", locale: locale))
        .accessibilityIdentifier("home-small-ledgers")
    }
}

extension EnvironmentValues {
    /// 各小账本的名字，首页明细把它写在分类后面；没建过小账本时是空的。
    @Entry var smallLedgerNames: [UUID: String] = [:]
}

/// 翻页：旧的一页绕着左边翻过去，露出底下新的一页。
private struct SmallLedgerPageTurn: ViewModifier {
    /// 翻了多少，0 是没翻，1 是翻过去了。
    let progress: Double

    func body(content: Content) -> some View {
        content
            .background(Color(.paperBackground).ignoresSafeArea())
            .overlay {
                // 翻起来的一侧有一点影子
                LinearGradient(
                    colors: [.clear, Color.primary.opacity(0.13)], startPoint: .center, endPoint: .trailing
                )
                .opacity(progress > 0 ? 1 : 0)
                .allowsHitTesting(false)
            }
            .rotation3DEffect(.degrees(-100 * progress), axis: (x: 0, y: 1, z: 0), anchor: .leading, perspective: 0.35)
            .opacity(progress >= 1 ? 0 : 1)
    }
}

extension AnyTransition {
    /// 换一本账时的翻页；打开「减少动态效果」时只淡入淡出。
    ///
    /// - Parameter reduceMotion: 是否减少动态效果。
    static func smallLedgerPageTurn(reduceMotion: Bool) -> AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .identity,
            removal: .modifier(active: SmallLedgerPageTurn(progress: 1), identity: SmallLedgerPageTurn(progress: 0))
        )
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
