import AVFoundation
import SwiftUI

/// 公告弹层：顶上一行小字、标题、一句正文、礼物、视频，底部主按钮和「知道了」。
///
/// 版式见 `docs/prototypes/2026-12-23-announcement.html`。高度跟着内容走；字号很大时最高到整屏，里面可以滚动。
struct AnnouncementSheet: View {
    @Environment(\.locale) private var locale

    /// 领礼物进行到哪一步。
    private enum ClaimPhase: Equatable {
        case idle
        case claiming
        /// 没领到，可以再点。
        case failed
        /// 已经结束，领不了了。
        case ended
    }

    /// 要显示的公告。
    let presentation: AnnouncementStore.Presentation

    /// 是否已登录；没登录时礼物按钮是「登录后领取」。
    let isSignedIn: Bool

    /// 现在是不是会员；是的话送的天数接在后面。
    let isMember: Bool

    /// 会员每月的点数，送的会员也带。
    let monthlyPoints: Int

    /// 点了「去看看」「查看详情」。
    let onOpen: (Announcement.Action) -> Void

    /// 点了「登录后领取」。
    let onSignIn: () -> Void

    /// 领礼物，失败时抛 `AnnouncementClaimError`；成功后由外面关掉弹层。
    let onClaim: () async throws -> Void

    /// 点了「知道了」。
    let onClose: () -> Void

    @State private var claimPhase: ClaimPhase = .idle

    private var announcement: Announcement { presentation.announcement }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            if let gift = announcement.gift {
                giftCard(gift)
            }
            if presentation.media.image != nil || presentation.media.video != nil {
                AnnouncementClipView(media: presentation.media, title: announcement.title)
            }
            actions
        }
        .lightConsentSheet()
        .interactiveDismissDisabled(claimPhase == .claiming)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("announcement-sheet")
    }

    /// 类型小字、标题和正文。
    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle()
                    .fill(Color(.ledgerRed))
                    .frame(width: 6, height: 6)
                Text(text(announcement.kind.titleKey))
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .combine)

            Text(announcement.title)
                .font(.system(.title2, design: .serif, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)

            if let body = announcement.body {
                Text(body)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 送什么：点数一行、会员一行，画在手绘框里。
    ///
    /// - Parameter gift: 礼物。
    private func giftCard(_ gift: Announcement.Gift) -> some View {
        LedgerCard(seed: 233) {
            if gift.points > 0 {
                giftRow(
                    title: format("announcement.gift.points", gift.points),
                    detail: format("announcement.gift.points.detail", gift.pointsValidDays)
                )
            }
            if gift.membershipDays > 0 {
                giftRow(
                    title: format("announcement.gift.membership", gift.membershipDays),
                    detail: format(
                        isMember ? "announcement.gift.membership.detail.member" : "announcement.gift.membership.detail",
                        monthlyPoints
                    )
                )
            }
        }
    }

    /// 礼物的一行：左边送什么，右边写明有效期、带什么。
    private func giftRow(title: String, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(.title3, design: .serif, weight: .semibold))
            Spacer(minLength: 12)
            Text(detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
        .ledgerCardRow()
        .accessibilityElement(children: .combine)
    }

    /// 主按钮和「知道了」；没有主按钮、或礼物已经结束时，「知道了」就是主按钮。
    private var actions: some View {
        VStack(spacing: 4) {
            if claimPhase == .failed || claimPhase == .ended {
                Text(text(claimPhase == .ended ? "announcement.gift.ended" : "announcement.gift.failed"))
                    .font(.footnote)
                    .foregroundStyle(Color(.ledgerRed))
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 6)
            }
            if let primary {
                Button(action: primary.action) {
                    ZStack {
                        Text(primary.title)
                            .opacity(claimPhase == .claiming ? 0 : 1)
                        if claimPhase == .claiming {
                            // 按钮底是墨色，转圈用反色才看得见
                            ProgressView()
                                .tint(Color(.onAccent))
                        }
                    }
                }
                .buttonStyle(OnboardingPrimaryButtonStyle())
                .accessibilityIdentifier("announcement-primary")

                Button(text("announcement.ok"), action: onClose)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityIdentifier("announcement-ok")
            } else {
                Button(text("announcement.ok"), action: onClose)
                    .buttonStyle(OnboardingPrimaryButtonStyle())
                    .accessibilityIdentifier("announcement-ok")
            }
        }
        .disabled(claimPhase == .claiming)
    }

    /// 主按钮的文字和动作；没有时为 nil。
    private var primary: (title: String, action: () -> Void)? {
        if announcement.gift != nil {
            guard claimPhase != .ended else { return nil }
            return isSignedIn
                ? (text("announcement.gift.claim"), claim)
                : (text("announcement.gift.signIn"), onSignIn)
        }
        switch announcement.action {
        case let action? where isPage(action):
            return (text("announcement.action.page"), { onOpen(action) })
        case let action?:
            return (text("announcement.action.web"), { onOpen(action) })
        case nil:
            return nil
        }
    }

    private func isPage(_ action: Announcement.Action) -> Bool {
        if case .page = action { return true }
        return false
    }

    /// 点「领取」：转圈，失败时把原因写在按钮上面。
    private func claim() {
        claimPhase = .claiming
        Task {
            do {
                try await onClaim()
            } catch AnnouncementClaimError.ended {
                claimPhase = .ended
            } catch {
                claimPhase = .failed
            }
        }
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }

    private func format(_ key: String, _ value: Int) -> String {
        String(format: text(key), locale: locale, value)
    }
}

/// 公告的视频：无声循环，外面一圈手绘边。开了「减弱动态效果」、或视频没下成时显示静态图。
private struct AnnouncementClipView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    /// 视频和静态图的统一尺寸：1036×712。
    private static let aspectRatio: CGFloat = 1036 / 712

    /// 视频和静态图。
    let media: AnnouncementMedia

    /// 给旁白读的说明。
    let title: String

    var body: some View {
        ZStack {
            if let image = media.image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            }
            // 视频盖在静态图上面，第一帧出来前看到的是静态图，不会闪一下空白
            if let video = media.video, !reduceMotion {
                LoopingVideoView(url: video, isPlaying: scenePhase == .active)
            }
        }
        .aspectRatio(Self.aspectRatio, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            HandDrawnBox(cornerRadius: 20, seed: 57)
                .stroke(Color.primary.opacity(0.4), style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round))
        }
        .accessibilityElement()
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isImage)
    }
}

/// 循环播放本机的一段无声视频。
private struct LoopingVideoView: UIViewRepresentable {
    /// 本机视频文件。
    let url: URL

    /// 要不要播；App 退到后台时停。
    let isPlaying: Bool

    func makeUIView(context: Context) -> LoopingPlayerView {
        LoopingPlayerView(url: url)
    }

    func updateUIView(_ view: LoopingPlayerView, context: Context) {
        view.setPlaying(isPlaying)
    }

    static func dismantleUIView(_ view: LoopingPlayerView, coordinator: ()) {
        view.setPlaying(false)
    }
}

/// 只有一个播放图层的视图。不碰音频会话，视频本身也没有声音，不会打断用户正在听的歌。
private final class LoopingPlayerView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }

    private let player: AVQueuePlayer

    /// 循环播放；要一直持有，放掉就不循环了。
    private let looper: AVPlayerLooper

    init(url: URL) {
        let player = AVQueuePlayer()
        self.player = player
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        super.init(frame: .zero)
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        let playerLayer = layer as? AVPlayerLayer
        playerLayer?.player = player
        playerLayer?.videoGravity = .resizeAspectFill
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("只在代码里创建")
    }

    func setPlaying(_ isPlaying: Bool) {
        if isPlaying {
            player.play()
        } else {
            player.pause()
        }
    }
}
