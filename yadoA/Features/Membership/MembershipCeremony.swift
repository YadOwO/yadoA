import SwiftUI

/// 开通成功的仪式（设计稿 A「盖印会员证」）：会员页的灯暗下来，一张纸质会员证从下面托起，
/// 写上持有人的名字，会员印悬在落款上方蓄一下力、一下盖实，然后本月点数数上来、解锁的几项依次打勾，最后出现「收下」。
///
/// - 只在真的新开通时出现（`MembershipStore.welcome`），恢复购买、续费不播。
/// - 点画面任意处直接跳到最后；打开「减弱动态效果」或读屏时直接显示盖好的样子。
/// - 持有人只在登录时写昵称；没登录不写这一栏。
/// - 会员证是一张实物纸，深浅模式下都是纸色。
struct MembershipCeremonyView: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

    /// 开通结果：到期日、点数到账情况。
    let welcome: MembershipStore.Welcome

    /// 每月送的点数。
    let monthlyPoints: Int

    /// 开通的周期；取不到时会员证上不写方案。
    let period: AIMembershipPeriod?

    /// 持有人（登录账号的昵称）；没登录时为 nil。
    let holderName: String?

    /// 会员页的触感引擎。
    let haptics: MembershipHaptics

    /// 点「收下」。
    let onAccept: () -> Void

    /// 仪式进行到哪一步。
    @State private var state = MembershipCeremonyState()

    /// 正在播的仪式；跳过或离开时取消。
    @State private var playback: Task<Void, Never>?

    var body: some View {
        GeometryReader { proxy in
            // 矮屏（SE、mini）整体收小一点，会员证、点数和按钮都放得下
            let scale: CGFloat = proxy.size.height < 700 ? 0.84 : proxy.size.height < 780 ? 0.92 : 1
            VStack(spacing: 0) {
                Spacer(minLength: 8)
                    .frame(maxHeight: 60)
                certificate(scale: scale)
                Spacer(minLength: 18)
                    .frame(maxHeight: 64)
                summary(scale: scale)
                Spacer(minLength: 16)
                acceptButton
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 8)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            skip()
        }
        .onAppear {
            guard playback == nil else { return }
            playback = Task {
                do {
                    try await play()
                } catch {
                    // 跳过或离开时取消，后面的步骤不再执行
                }
            }
        }
        .onDisappear {
            playback?.cancel()
        }
    }

    // MARK: - 会员证

    /// 会员证：保持纸色（浅色外观），从下面托起；盖印那一下整张纸微微一沉。
    private func certificate(scale: CGFloat) -> some View {
        MembershipCertificate(
            holderName: holderName,
            planText: period.map { text($0 == .year ? "membership.plan.year" : "membership.plan.month") },
            validUntilText: welcome.expiresAt.map { $0.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).locale(locale)) },
            signDateText: Date.now.formatted(Date.FormatStyle(date: .long, time: .omitted).locale(locale)),
            state: state,
            scale: scale
        )
        .environment(\.colorScheme, .light)
        .keyframeAnimator(initialValue: 1.0, trigger: state.stampCount) { content, value in
            content.scaleEffect(value)
        } keyframes: { _ in
            KeyframeTrack(\.self) {
                CubicKeyframe(0.982, duration: 0.11)
                SpringKeyframe(1, duration: 0.3, spring: .snappy)
            }
        }
        .rotation3DEffect(
            .degrees(state.isCertificateIn ? 0 : 24),
            axis: (x: 1, y: 0, z: 0),
            anchor: .bottom,
            perspective: 0.5
        )
        .scaleEffect(state.isCertificateIn ? (state.isLeaving ? 0.97 : 1) : 0.94, anchor: .bottom)
        .offset(y: state.isCertificateIn ? 0 : 120)
        .opacity(state.isCertificateIn ? 1 : 0)
    }

    // MARK: - 点数和解锁的功能

    /// 盖完印后浮上来：本月点数（能数的从 0 数上来），下面一排解锁的功能，各带一个红勾。
    private func summary(scale: CGFloat) -> some View {
        let unlocked = Self.unlockedPerks(monthlyPoints: monthlyPoints)
        return VStack(spacing: 14 * scale) {
            pointsLine(scale: scale)
            LedgerFlowLayout(spacing: 10, centersRows: true) {
                ForEach(Array(unlocked.enumerated()), id: \.element.id) { index, perk in
                    HStack(spacing: 5) {
                        HandDrawnTick(progress: state.unlockedTicked > index ? 1 : 0)
                            .frame(width: 15, height: 9)
                            .animation(.easeOut(duration: 0.3).delay(0.12), value: state.unlockedTicked)
                        Text(perk.title(locale: locale))
                            .font(.system(size: 13.5 * scale))
                            .foregroundStyle(MembershipInk.secondary)
                    }
                    .opacity(state.unlockedShown > index ? 1 : 0)
                    .offset(y: state.unlockedShown > index ? 0 : 6)
                    .animation(.spring(response: 0.38, dampingFraction: 0.82), value: state.unlockedShown)
                }
            }
            .accessibilityElement(children: .combine)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .opacity(state.showsSummary ? 1 : 0)
        .offset(y: state.showsSummary ? 0 : 10)
        .animation(.spring(response: 0.5, dampingFraction: 0.85), value: state.showsSummary)
    }

    /// 点数那一行：到账了从 0 数到本月点数；测试购买、还没到账、点数不发到当前账号时写一句说明。
    @ViewBuilder
    private func pointsLine(scale: CGFloat) -> some View {
        if let points = Self.countablePoints(welcome) {
            MembershipPointsCount(
                value: state.points,
                format: text("membership.welcome.points_format"),
                locale: locale,
                scale: scale
            )
            .foregroundStyle(MembershipInk.label)
            .accessibilityLabel(Text(String(format: text("membership.welcome.points_format"), locale: locale, "\(points)")))
        } else {
            Text(pointsNote)
                .font(.system(size: 15 * scale, design: .serif))
                .foregroundStyle(MembershipInk.label)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// 点数不能数时的一句说明。
    private var pointsNote: String {
        if welcome.withheldReason != nil {
            return text("membership.welcome.points_withheld")
        }
        if let note = MembershipSheet.pointsRecipientNote(welcome.pointsRecipient, monthlyPoints: monthlyPoints, locale: locale) {
            return note
        }
        return text("membership.welcome.points_later")
    }

    /// 「收下」：纸白胶囊，仪式播到最后才浮上来。
    private var acceptButton: some View {
        Button {
            guard state.showsAccept, !state.isLeaving else { return }
            withAnimation(.easeOut(duration: 0.3)) { state.isLeaving = true }
            onAccept()
        } label: {
            Text(text("membership.ceremony.accept"))
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(MembershipInk.onLabel)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Capsule().fill(MembershipInk.label))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(state.showsAccept ? 1 : 0)
        .offset(y: state.showsAccept ? 0 : 12)
        .animation(.spring(response: 0.5, dampingFraction: 0.85), value: state.showsAccept)
        .allowsHitTesting(state.showsAccept)
        .accessibilityHidden(!state.showsAccept)
        .accessibilityIdentifier("membership-welcome-accept")
    }

    // MARK: - 播放

    /// 按设计稿的节奏播一遍；每一步之间的等待被取消时抛错，整段停下。
    private func play() async throws {
        let unlockedCount = Self.unlockedPerks(monthlyPoints: monthlyPoints).count
        if reduceMotion || voiceOverEnabled {
            // 直接显示盖好的样子：不碰盖印次数（不触发纸面微沉、印泥晕开），也关掉各处的隐式动画
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                state.finish(
                    unlockedCount: unlockedCount,
                    points: Self.countablePoints(welcome),
                    animatesStamp: false
                )
            }
            haptics.settle()
            announceWelcome()
            return
        }
        announceWelcome()
        // 会员页先淡出，灯暗下来
        try await pause(350)

        // 会员证从下面托起
        withAnimation(.timingCurve(0.2, 1.1, 0.3, 1, duration: 0.9)) { state.isCertificateIn = true }
        haptics.swell(duration: 0.7)
        try await pause(650)

        // 写持有人的名字，下划线跟着画
        if holderName != nil {
            withAnimation(.timingCurve(0.45, 0, 0.4, 1, duration: 0.62)) { state.nameProgress = 1 }
            withAnimation(.timingCurve(0.45, 0, 0.4, 1, duration: 0.6).delay(0.12)) { state.underlineProgress = 1 }
            haptics.pen(duration: 0.6)
            try await pause(700)
        } else {
            try await pause(150)
        }

        // 印悬到落款上方，蓄一下力
        withAnimation(.easeOut(duration: 0.32)) { state.seal = .hovering }
        haptics.charge(duration: 0.5)
        try await pause(520)

        // 一下盖实：碰到纸那一刻最重的一下，纸面微沉、印泥晕开，再轻轻回弹
        withAnimation(.timingCurve(0.75, 0, 0.95, 0.45, duration: 0.19)) { state.seal = .pressed }
        try await pause(185)
        haptics.stamp()
        state.stampCount += 1
        withAnimation(.spring(response: 0.22, dampingFraction: 0.55)) { state.seal = .settled }
        try await pause(410)

        // 点数浮上来，从 0 数到本月点数
        state.showsSummary = true
        try await pause(150)
        if let points = Self.countablePoints(welcome) {
            withAnimation(.timingCurve(0.215, 0.61, 0.355, 1, duration: 0.7)) { state.points = Double(points) }
            haptics.count(duration: 0.7, steps: 10)
            try await pause(720)
        }

        // 解锁的功能依次打勾，最后一项打勾时「收下」浮上来
        for index in 0 ..< unlockedCount {
            state.unlockedShown = index + 1
            state.unlockedTicked = index + 1
            haptics.tick()
            if index == unlockedCount - 1 {
                state.showsAccept = true
            }
            try await pause(110)
        }
        state.showsAccept = true
        state.isFinished = true
    }

    /// 点画面跳到最后：还没盖印时补上盖印那一下触感。
    private func skip() {
        guard !state.isFinished else { return }
        playback?.cancel()
        let hadStamped = state.stampCount > 0
        withAnimation(.easeOut(duration: 0.25)) {
            state.finish(
                unlockedCount: Self.unlockedPerks(monthlyPoints: monthlyPoints).count,
                points: Self.countablePoints(welcome)
            )
        }
        if !hadStamped {
            haptics.stamp()
        }
    }

    /// 读屏念一句「欢迎成为会员」。
    private func announceWelcome() {
        AccessibilityNotification.Announcement(text("membership.welcome.title")).post()
    }

    /// 等一段时间；被取消时抛错。
    private func pause(_ milliseconds: Int) async throws {
        try await Task.sleep(for: .milliseconds(milliseconds))
    }

    // MARK: - 数据

    /// 能从 0 数上来的点数：正式购买、发到当前账号、已经到账时才有。
    ///
    /// - Parameter welcome: 开通结果。
    /// - Returns: 到账的点数；不能数时为 nil。
    static func countablePoints(_ welcome: MembershipStore.Welcome) -> Int? {
        guard welcome.withheldReason == nil, welcome.pointsRecipient == .currentAccount else { return nil }
        guard let points = welcome.creditedPoints, points > 0 else { return nil }
        return points
    }

    /// 解锁的功能：会员页权益里除了每月点数（点数单独一行）的几项。
    ///
    /// - Parameter monthlyPoints: 每月送的点数。
    /// - Returns: 按会员页的顺序。
    static func unlockedPerks(monthlyPoints: Int) -> [MembershipPerk] {
        MembershipPerk.groups(monthlyPoints: monthlyPoints)
            .flatMap(\.perks)
            .filter { $0.id != "points" }
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 开通仪式进行到哪一步。
struct MembershipCeremonyState: Equatable {
    /// 会员印的位置。
    enum Seal: Equatable {
        /// 还没出现：在更高、更大、更斜的地方。
        case hidden

        /// 悬在落款上方，带影子。
        case hovering

        /// 刚压到纸上，略微压扁。
        case pressed

        /// 盖好了。
        case settled
    }

    /// 会员证是否已经托起。
    var isCertificateIn = false

    /// 名字写到哪儿了（0～1）。
    var nameProgress: CGFloat = 0

    /// 名字下划线画到哪儿了（0～1）。
    var underlineProgress: CGFloat = 0

    /// 会员印。
    var seal = Seal.hidden

    /// 盖印的次数：变化时纸面微沉、印泥晕开。
    var stampCount = 0

    /// 点数和解锁的功能是否浮上来了。
    var showsSummary = false

    /// 数到的点数。
    var points: Double = 0

    /// 已经出现的解锁功能数。
    var unlockedShown = 0

    /// 已经打勾的解锁功能数。
    var unlockedTicked = 0

    /// 「收下」是否出现。
    var showsAccept = false

    /// 是否播完（或跳过）。
    var isFinished = false

    /// 是否点了「收下」，正在退场。
    var isLeaving = false

    /// 直接跳到最后。
    ///
    /// - Parameters:
    ///   - unlockedCount: 解锁的功能数。
    ///   - points: 到账的点数；不能数时为 nil。
    ///   - animatesStamp: 是否播盖印那一下（纸面微沉、印泥晕开）；减弱动态效果或读屏时传 `false`，印直接是盖好的样子。
    mutating func finish(unlockedCount: Int, points: Int?, animatesStamp: Bool = true) {
        isCertificateIn = true
        nameProgress = 1
        underlineProgress = 1
        if seal != .settled {
            seal = .settled
            if animatesStamp {
                stampCount += 1
            }
        }
        showsSummary = true
        if let points { self.points = Double(points) }
        unlockedShown = unlockedCount
        unlockedTicked = unlockedCount
        showsAccept = true
        isFinished = true
    }
}

/// 「本月 300 点已到账」：数字单独放大，能从 0 数上来（数字随动画逐帧变化）。
private struct MembershipPointsCount: View, Animatable {
    /// 当前显示的数。
    var value: Double

    /// 带 `%@` 的文案。
    let format: String

    /// 当前语言。
    let locale: Locale

    /// 尺寸倍数。
    let scale: CGFloat

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        let parts = format.components(separatedBy: "%@")
        var line = AttributedString(parts.first ?? "")
        var number = AttributedString(Int(value.rounded()).formatted(.number.locale(locale)))
        number.font = .system(size: 26 * scale, design: .serif)
        line.append(number)
        line.append(AttributedString(parts.dropFirst().joined(separator: "%@")))
        return Text(line)
            .font(.system(size: 17 * scale, design: .serif))
            .monospacedDigit()
    }
}

/// 纸质会员证：双线手绘框、顶上压一行「MEMBERSHIP」、小 A 徽记、会员名称，持有人的名字写在下划线上，
/// 下面两栏写方案和有效期，右下角落款（App 名和开通日期），会员印盖在落款上。
///
/// 放在浅色外观下用（`environment(\.colorScheme, .light)`）：纸色、墨色、印泥红都取浅色那一套。
private struct MembershipCertificate: View {
    @Environment(\.locale) private var locale

    /// 持有人；没登录时为 nil，不写这一栏。
    let holderName: String?

    /// 方案（年付、月付）；取不到时为 nil。
    let planText: String?

    /// 有效期至；取不到时为 nil。
    let validUntilText: String?

    /// 落款日期。
    let signDateText: String

    /// 仪式进行到哪一步。
    let state: MembershipCeremonyState

    /// 尺寸倍数。
    let scale: CGFloat

    /// 次要文字的墨色浓度。
    private static let faint = 0.55

    var body: some View {
        VStack(spacing: 0) {
            MembershipMark(ink: .primary)
                .frame(width: 30 * scale, height: 36 * scale)
            Text(text("membership.name"))
                .font(.system(size: 23 * scale, weight: .bold, design: .serif))
                .tracking(1)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.top, 10 * scale)
            HandDrawnRule(seed: 303)
                .stroke(Color.primary.opacity(0.45), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                .frame(height: 4)
                .padding(.horizontal, 26 * scale)
                .padding(.top, 16 * scale)
            if let holderName {
                holder(holderName)
            }
            columns
            signature
        }
        .foregroundStyle(Color.primary)
        .padding(.top, 32 * scale)
        .padding(.horizontal, 24 * scale)
        .padding(.bottom, 24 * scale)
        .frame(width: 305 * scale)
        .background { paper }
        .overlay(alignment: .top) { tab }
        .accessibilityElement(children: .combine)
    }

    /// 持有人：小字标签，名字从左往右写出来，下划线跟着画。
    private func holder(_ name: String) -> some View {
        VStack(spacing: 0) {
            Text(text("membership.certificate.holder"))
                .font(.system(size: 11 * scale))
                .tracking(3 * scale)
                .foregroundStyle(Color.primary.opacity(Self.faint))
                .padding(.top, 18 * scale)
            Text(verbatim: name)
                .font(.system(size: 38 * scale, design: .serif))
                .lineLimit(1)
                .minimumScaleFactor(0.4)
                .frame(height: 50 * scale)
                .padding(.horizontal, 8 * scale)
                .mask(alignment: .leading) {
                    Rectangle()
                        .scaleEffect(x: max(state.nameProgress, 0.001), y: 1, anchor: .leading)
                }
            HandDrawnRule(seed: 304)
                .trim(from: 0, to: state.underlineProgress)
                .stroke(Color.primary.opacity(0.7), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                .frame(height: 4)
                .padding(.horizontal, 56 * scale)
        }
    }

    /// 方案和有效期两栏，中间一道细竖线；取不到的一栏不写。
    @ViewBuilder
    private var columns: some View {
        let items = [
            (text("membership.certificate.plan"), planText),
            (text("membership.certificate.valid_until"), validUntilText),
        ]
        .compactMap { label, value in value.map { (label, $0) } }
        if !items.isEmpty {
            HStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    VStack(spacing: 3 * scale) {
                        Text(verbatim: item.0)
                            .font(.system(size: 10.5 * scale))
                            .tracking(1)
                            .foregroundStyle(Color.primary.opacity(Self.faint))
                        Text(verbatim: item.1)
                            .font(.system(size: 14 * scale, design: .serif))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .leading) {
                        if index > 0 {
                            Rectangle()
                                .fill(Color.primary.opacity(0.15))
                                .frame(width: 1)
                                .padding(.vertical, 4 * scale)
                        }
                    }
                }
            }
            .padding(.top, 18 * scale)
        }
    }

    /// 落款：App 名和开通日期，靠右；会员印压在落款右侧。
    private var signature: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(spacing: 2 * scale) {
                Text(text("app.name"))
                Text(verbatim: signDateText)
            }
            .font(.system(size: 12.5 * scale, design: .serif))
            .foregroundStyle(Color.primary.opacity(Self.faint))
            .multilineTextAlignment(.center)
            .overlay(alignment: .trailing) {
                seal
                    .offset(x: 24 * scale, y: -2 * scale)
            }
        }
        .padding(.trailing, 34 * scale)
        .padding(.top, 20 * scale)
    }

    /// 会员印：先悬在半空（大一圈、斜一点、带影子），再一下压实；压实时印泥在纸上晕开一圈。
    private var seal: some View {
        let size = 76 * scale
        let phase = state.seal
        let isHovering = phase == .hovering
        let lift: CGFloat = state.isLeaving ? 1.08 : 1
        return ZStack {
            MembershipStampBloom(trigger: state.stampCount)
                .frame(width: 170 * scale, height: 170 * scale)
            MembershipSealFace(size: size, seed: 41)
                .shadow(color: .black.opacity(isHovering ? 0.3 : 0), radius: isHovering ? 14 : 0, y: isHovering ? 18 : 0)
                .scaleEffect(Self.sealScale(phase) * lift)
                .rotationEffect(.degrees(Self.sealAngle(phase)))
                .offset(y: phase == .hidden ? -40 * scale : isHovering ? -26 * scale : 0)
                .opacity(phase == .hidden ? 0 : 1)
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 纸：纸色底、细密的纸纹、两道手绘框线，底下一层落在暗处的影子。
    private var paper: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return ZStack {
            shape
                .fill(Color(.paperBackground))
                .shadow(color: .black.opacity(0.5), radius: 30, y: 30)
            MembershipPaperGrain()
                .clipShape(shape)
            HandDrawnBox(cornerRadius: 4, seed: 301)
                .stroke(Color.primary.opacity(0.8), style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round))
                .padding(10)
            HandDrawnBox(cornerRadius: 3, seed: 302)
                .stroke(Color.primary.opacity(0.3), style: StrokeStyle(lineWidth: 0.8, lineCap: .round, lineJoin: .round))
                .padding(15)
        }
    }

    /// 顶上压在框线上的一行小字。
    private var tab: some View {
        Text(verbatim: "MEMBERSHIP")
            .font(.system(size: 10.5 * scale, design: .serif))
            .tracking(3.5 * scale)
            .foregroundStyle(Color.primary.opacity(Self.faint))
            .padding(.horizontal, 10 * scale)
            .background(Color(.paperBackground))
            .padding(.top, 3 * scale)
            .accessibilityHidden(true)
    }

    /// 印在各阶段的大小：悬着时大一圈，压下去那一刻略扁。
    private static func sealScale(_ phase: MembershipCeremonyState.Seal) -> CGFloat {
        switch phase {
        case .hidden: 2.4
        case .hovering: 2.1
        case .pressed: 0.96
        case .settled: 1
        }
    }

    /// 印在各阶段的角度：盖好后和别处的会员印一样往左歪 9°，悬着时多歪一点。
    private static func sealAngle(_ phase: MembershipCeremonyState.Seal) -> Double {
        switch phase {
        case .hidden: -21
        case .hovering: -19
        case .pressed, .settled: -9
        }
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 盖印时印泥在纸上晕开的一圈淡红：一下亮起，向外散开并淡去。
private struct MembershipStampBloom: View {
    /// 一帧的大小和浓淡。
    struct Frame {
        /// 缩放。
        var scale: CGFloat = 0.35

        /// 不透明度。
        var opacity: Double = 0
    }

    /// 变化时晕开一次（盖印次数）。
    let trigger: Int

    var body: some View {
        let red = Color(.ledgerRed)
        Circle()
            .fill(
                EllipticalGradient(
                    stops: [
                        .init(color: red.opacity(0.45), location: 0),
                        .init(color: red.opacity(0.12), location: 0.6),
                        .init(color: red.opacity(0), location: 1),
                    ],
                    center: .center,
                    endRadiusFraction: 0.5
                )
            )
            .keyframeAnimator(initialValue: Frame(), trigger: trigger) { content, frame in
                content
                    .scaleEffect(frame.scale)
                    .opacity(frame.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.scale) {
                    MoveKeyframe(0.35)
                    SpringKeyframe(1.9, duration: 0.9, spring: .smooth(duration: 0.9))
                }
                KeyframeTrack(\.opacity) {
                    MoveKeyframe(0.9)
                    LinearKeyframe(0, duration: 0.9, timingCurve: .easeOut)
                }
            }
    }
}

/// 纸纹：按固定种子撒一层极淡的小点，每次画成同一个样子。
private struct MembershipPaperGrain: View {
    var body: some View {
        Canvas { context, size in
            var jitter = HandDrawnJitter(seed: "membership.certificate.grain".handDrawnSeed)
            let fiber = Color(red: 0.35, green: 0.32, blue: 0.26)
            let count = Int(size.width * size.height / 120)
            for _ in 0 ..< count {
                let x = (jitter.next() + 1) / 2 * size.width
                let y = (jitter.next() + 1) / 2 * size.height
                let radius = 0.3 + (jitter.next() + 1) / 2 * 0.5
                let opacity = 0.05 + (jitter.next() + 1) / 2 * 0.07
                let dot = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
                context.fill(Path(ellipseIn: dot), with: .color(fiber.opacity(opacity)))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
