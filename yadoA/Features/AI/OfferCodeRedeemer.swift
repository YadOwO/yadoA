import Foundation
import Observation
import StoreKit
import SwiftUI

/// 兑换码：打开 Apple 的兑换框，等兑换来的交易入账，再告诉页面兑到了什么。整个 App 共用一份，在根视图注入环境。
///
/// 码在 App Store Connect 里生成，只能在 Apple 的兑换框里输入（审核指南 3.1.1 不允许用自己的码解锁会员和点数），
/// 码对不对、能不能兑都由 Apple 判断和提示，这里只管兑换成功以后的事。
///
/// 兑换来的交易有两条路过来：iOS 27 起兑换框直接把交易给出来；iOS 18～26 只能等 StoreKit 的交易更新
/// （`AIPointsShop.startObservingTransactions`，交给 `receive(_:result:)`）。两条路同一次兑换只报一次结果。
/// 交易更新里的续订等不是兑换码换来的会员交易忽略，不当作这次兑换的。
/// 兑换框关掉以后才报结果，免得开通仪式和提示在 Apple 的界面底下播完。
@Observable
final class OfferCodeRedeemer {
    /// 兑到了什么。
    enum Outcome: Equatable {
        /// 会员：`isNew` 为 true 表示原来不是会员，这次刚开通；原来就是会员时为 false。
        case membership(isNew: Bool)

        /// 点数包，带入账结果。
        case points(AIPointsShop.PurchaseNotice)

        /// 点数包，但还没登录：交易留在 StoreKit 里，登录后到账。
        case pointsAfterSignIn
    }

    /// 一次兑换的结果，带上是哪一次的：点数页和会员页可能同时开着，各自只认自己打开的那一次。
    struct Redemption: Equatable {
        /// 哪一次兑换，见 `open(startsCeremony:)`。
        let sessionID: UUID

        /// 兑到了什么。
        let outcome: Outcome
    }

    /// 一次兑换：从打开兑换框到等完交易。
    private struct Session {
        /// 区分每一次兑换。
        let id = UUID()

        /// 打开兑换框时是不是会员，用来分清新开通和给现有会员兑换。
        let wasMember: Bool

        /// 新开通会员时要不要准备开通仪式：只有会员页会播，别的页面用轻提示。
        var startsCeremony: Bool

        /// 兑换框关掉的时刻；还开着时为 nil。
        var closedAt: Date?

        /// 兑换框还开着时就到了的交易，关掉后再报。
        var arrival: (transaction: AIStoreTransaction, result: AIPointsShop.DeliveryResult)?
    }

    /// 最近一次兑换的结果；页面弹过提示后调 `clearRedemption()` 清空。
    private(set) var redemption: Redemption?

    /// 正在进行的兑换；没有时为 nil。
    private var session: Session?

    /// 兑换框关掉后再等交易多久。超过了才到的交易照常入账，只是不再当作这次兑换弹提示（可能是续订）。
    static let arrivalWindow: TimeInterval = 60

    /// 查询现在是不是会员的动作。
    private let isMember: () -> Bool

    /// 上传一笔交易入账，通常是 `AIPointsShop.deliver(_:)`。
    private let deliver: (AIStoreTransaction) async -> AIPointsShop.DeliveryResult

    /// 重新判断会员，通常是 `MembershipStore.refresh()`。
    private let refreshMembership: () async -> Void

    /// 准备会员页的开通仪式，通常是 `MembershipStore.welcomeRedeemed(_:result:)`。
    private let prepareWelcome: (AIStoreTransaction, AIPointsShop.DeliveryResult) async -> Void

    /// 当前时间；测试注入。
    private let now: () -> Date

    /// 创建兑换码状态。
    ///
    /// - Parameters:
    ///   - isMember: 查询现在是不是会员的动作。
    ///   - deliver: 上传一笔交易入账。
    ///   - refreshMembership: 重新判断会员。
    ///   - prepareWelcome: 准备会员页的开通仪式。
    ///   - now: 当前时间；测试注入。
    init(
        isMember: @escaping () -> Bool,
        deliver: @escaping (AIStoreTransaction) async -> AIPointsShop.DeliveryResult,
        refreshMembership: @escaping () async -> Void,
        prepareWelcome: @escaping (AIStoreTransaction, AIPointsShop.DeliveryResult) async -> Void,
        now: @escaping () -> Date = Date.init
    ) {
        self.isMember = isMember
        self.deliver = deliver
        self.refreshMembership = refreshMembership
        self.prepareWelcome = prepareWelcome
        self.now = now
    }

    /// 用点数充值和会员状态创建：交易经 `shop` 上传入账，会员由 `membership` 判断。
    ///
    /// - Parameters:
    ///   - shop: 点数充值，负责交易上传。
    ///   - membership: 会员状态。
    convenience init(shop: AIPointsShop, membership: MembershipStore) {
        self.init(
            isMember: { membership.isMember },
            deliver: { await shop.deliver($0) },
            refreshMembership: { await membership.refresh() },
            prepareWelcome: { await membership.welcomeRedeemed($0, result: $1) }
        )
    }

    /// 兑换框打开了：开始等这一次兑换的交易。
    ///
    /// - Parameter startsCeremony: 新开通会员时要不要准备开通仪式（会员页传 true）。
    /// - Returns: 这一次兑换的标识，页面用它认出自己的结果。
    func open(startsCeremony: Bool) -> UUID {
        let session = Session(wasMember: isMember(), startsCeremony: startsCeremony)
        self.session = session
        redemption = nil
        return session.id
    }

    /// 兑换框关掉了：交易已经到了就报结果；还没到时先重新判断一次会员，再等一会儿。重复调用无效。
    ///
    /// 现有会员兑换时这一期不变，免费的一期从下次续费接上，StoreKit 可能不给新交易；重新判断后会员页的到期说明会更新，
    /// 兑换成功由 Apple 的兑换框提示。
    func close() async {
        guard session != nil, session?.closedAt == nil else { return }
        session?.closedAt = now()
        if session?.arrival != nil {
            await settle()
        } else {
            await refreshMembership()
        }
    }

    /// 打开兑换框的页面已经离开，晚到的交易不再准备开通仪式，否则仪式会留在共享的会员状态里，下次打开会员页才播。
    ///
    /// - Parameter sessionID: 页面打开的那一次兑换；不是正在进行的这次时什么都不做。
    func cancelCeremony(for sessionID: UUID) {
        guard session?.id == sessionID else { return }
        session?.startsCeremony = false
    }

    /// 兑换框直接给出了交易（iOS 27 起）：上传入账，再当作收到的交易处理。
    ///
    /// - Parameter transaction: 兑换来的交易。
    func redeemed(_ transaction: AIStoreTransaction) async {
        let result = await deliver(transaction)
        await accept(transaction, result: result)
        await refreshMembership()
    }

    /// 收到一笔交易更新里已经传过的交易：正在兑换（或刚关掉兑换框）时当作这次兑换来的，否则不管。
    /// 续订等不是兑换码换来的会员交易一律忽略。
    ///
    /// - Parameters:
    ///   - transaction: 交易。
    ///   - result: 上传结果。
    func receive(_ transaction: AIStoreTransaction, result: AIPointsShop.DeliveryResult) async {
        // 点数包不按 isOfferCode 过滤：还没确认各系统版本都会给消耗型商品填 offer，过滤错了会丢掉到账提示
        if MembershipStore.period(forProductID: transaction.productID) != nil, !transaction.isOfferCode { return }
        await accept(transaction, result: result)
    }

    /// 把一笔交易记到正在进行的兑换上；兑换框已经关掉时直接报结果。
    ///
    /// - Parameters:
    ///   - transaction: 交易。
    ///   - result: 上传结果。
    private func accept(_ transaction: AIStoreTransaction, result: AIPointsShop.DeliveryResult) async {
        // 同一笔交易正从另一条路上传，由那边报结果
        guard result != .deferred(nil), let session else { return }
        if let closedAt = session.closedAt, now().timeIntervalSince(closedAt) > Self.arrivalWindow {
            self.session = nil
            return
        }
        self.session?.arrival = (transaction, result)
        if session.closedAt != nil {
            await settle()
        }
    }

    /// 页面弹过提示了。
    func clearRedemption() {
        redemption = nil
    }

    /// 报这次兑换的结果，这次兑换到此结束。
    private func settle() async {
        guard let session, let arrival = session.arrival else { return }
        self.session = nil
        guard let outcome = Self.outcome(
            productID: arrival.transaction.productID,
            result: arrival.result,
            wasMember: session.wasMember
        ) else { return }
        if outcome == .membership(isNew: true), session.startsCeremony {
            await prepareWelcome(arrival.transaction, arrival.result)
        }
        // 等仪式准备好的这段时间里又打开了一次兑换框时，不拿旧结果去打扰
        guard self.session == nil else { return }
        redemption = Redemption(sessionID: session.id, outcome: outcome)
    }

    /// 一笔兑换来的交易是什么结果（纯函数，便于测试）。
    ///
    /// 会员跟着这台设备的 Apple 账号，服务端没确认、还没登录也已经生效，所以会员交易不看上传结果。
    ///
    /// - Parameters:
    ///   - productID: 商品 ID。
    ///   - result: 上传结果。
    ///   - wasMember: 兑换之前是不是会员。
    /// - Returns: 兑到了什么；不用打扰用户时（交易已经退款）为 nil。
    static func outcome(productID: String, result: AIPointsShop.DeliveryResult, wasMember: Bool) -> Outcome? {
        if MembershipStore.period(forProductID: productID) != nil {
            return .membership(isNew: !wasMember)
        }
        if result == .deferred(.billing(.notSignedIn)) {
            return .pointsAfterSignIn
        }
        return AIPointsShop.notice(for: result).map(Outcome.points)
    }
}

// MARK: - 页面

extension View {
    /// 打开 Apple 的兑换框，兑换来的会员或点数入账后回调；用户没兑、关掉时不回调。
    ///
    /// - Parameters:
    ///   - isPresented: 是否显示兑换框。
    ///   - startsCeremony: 新开通会员时要不要准备开通仪式；只有会员页传 true。
    ///   - onToast: 要在这个页面上弹的提示；仪式已经说明结果时不会调用。
    /// - Returns: 能打开兑换框的视图。
    func offerCodeSheet(
        isPresented: Binding<Bool>,
        startsCeremony: Bool = false,
        onToast: @escaping (AppToast) -> Void
    ) -> some View {
        modifier(OfferCodeSheetModifier(isPresented: isPresented, startsCeremony: startsCeremony, onToast: onToast))
    }
}

/// 见 `offerCodeSheet(isPresented:startsCeremony:onToast:)`。
private struct OfferCodeSheetModifier: ViewModifier {
    @Environment(\.locale) private var locale

    /// 兑换码状态；预览中没有注入时为 nil，兑换框照样能开，只是没有提示。
    @Environment(OfferCodeRedeemer.self) private var redeemer: OfferCodeRedeemer?

    /// 是否显示兑换框。
    @Binding var isPresented: Bool

    /// 新开通会员时要不要准备开通仪式。
    let startsCeremony: Bool

    /// 要弹的提示。
    let onToast: (AppToast) -> Void

    /// 这个页面打开的是哪一次兑换。
    @State private var sessionID: UUID?

    func body(content: Content) -> some View {
        sheet(content)
            .onChange(of: isPresented) { _, isShown in
                if isShown {
                    sessionID = redeemer?.open(startsCeremony: startsCeremony)
                } else {
                    Task { await redeemer?.close() }
                }
            }
            .onDisappear {
                if let sessionID {
                    redeemer?.cancelCeremony(for: sessionID)
                }
            }
            .onChange(of: redeemer?.redemption) { _, redemption in
                guard let redemption, redemption.sessionID == sessionID else { return }
                redeemer?.clearRedemption()
                show(redemption.outcome)
            }
    }

    /// Apple 的兑换框：iOS 27 起会把兑换来的交易直接给出来，之前的系统只告诉我们关掉了，交易走交易更新。
    @ViewBuilder
    private func sheet(_ content: Content) -> some View {
        if #available(iOS 27, *) {
            content.offerCodeRedemption(options: [], isPresented: $isPresented) { result in
                switch result {
                case let .success(verification):
                    guard let transaction = AIStoreKitClient.storeTransaction(from: verification) else {
                        showFailure()
                        return
                    }
                    Task { await redeemer?.redeemed(transaction) }
                case let .failure(error):
                    handle(error)
                }
            }
        } else {
            content.offerCodeRedemption(isPresented: $isPresented) { result in
                if case let .failure(error) = result {
                    handle(error)
                }
            }
        }
    }

    /// 兑换框报错：用户自己关掉的不提示，其他的说一句没完成。码无效、已经用过由 Apple 在兑换框里提示。
    ///
    /// - Parameter error: 兑换框给的错误。
    private func handle(_ error: any Error) {
        if case StoreKitError.userCancelled = error { return }
        showFailure()
    }

    /// 弹「兑换没完成」。
    private func showFailure() {
        AppHaptics.play(.error)
        onToast(.error(AccountLocalization.string("offerCode.toast.failed", locale: locale)))
    }

    /// 按结果弹提示；播开通仪式时仪式已经说明了，不再弹。
    ///
    /// - Parameter outcome: 兑到了什么。
    private func show(_ outcome: OfferCodeRedeemer.Outcome) {
        if outcome == .membership(isNew: true), startsCeremony { return }
        let toast = outcome.toast(locale: locale)
        AppHaptics.play(toast.style == .error ? .error : .success)
        onToast(toast)
    }
}

extension OfferCodeRedeemer.Outcome {
    /// 这个结果的提示。
    ///
    /// - Parameter locale: 当前语言。
    /// - Returns: 轻提示。
    func toast(locale: Locale) -> AppToast {
        let text = { (key: String) in AccountLocalization.string(key, locale: locale) }
        switch self {
        case .membership(isNew: true):
            return .success(text("offerCode.toast.membershipStarted"))
        case .membership(isNew: false):
            return .success(text("offerCode.toast.membershipRedeemed"))
        case .pointsAfterSignIn:
            return .success(text("offerCode.toast.pointsAfterSignIn"))
        case let .points(notice):
            switch notice {
            case let .credited(points):
                return .success(
                    AccountLocalization.formatted(
                        "offerCode.toast.points_format",
                        value: points.formatted(.number.locale(locale)),
                        locale: locale
                    )
                )
            case .pending, .creditDelayed:
                return .success(text("offerCode.toast.pointsDelayed"))
            case .otherAccount:
                return .error(text("ai.store.notice.otherAccount.message"))
            case .cannotCredit, .failed:
                return .error(text("offerCode.toast.failed"))
            case .testPurchaseWithheld(.notAllowlisted):
                return .error(text("ai.store.notice.testWithheld.message"))
            case .testPurchaseWithheld(.dailyCap):
                return .error(text("ai.store.notice.testWithheld.dailyCap.message"))
            }
        }
    }
}
