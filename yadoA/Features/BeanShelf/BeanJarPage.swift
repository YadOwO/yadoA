import SwiftData
import SwiftUI

/// 点开豆架上的一罐：大罐子和几条小字，左右滑动看别的月份，下面能进那个月的报告、能分享。
///
/// 活动月份（`BeanJarEdition`）还没记满时，这一页就是活动页：右边一天一笔，按钮是「记一笔」；
/// 记满后第一次打开时，盖子落下、贴上封条、盖上红印，然后页底可以收下送的 AI 点数。
struct BeanJarPage: View {
    /// 架上的罐子，和豆架共用，点开时不用重读。
    private let store = BeanShelfStore.shared

    /// 打开时停在哪个月；架上没有这个月时停在这个月的罐子。
    let month: HomeMonth

    var body: some View {
        // 从首页或外部链接直接点开时要先读出这个月，免得先停在别的罐子上
        ZStack {
            if let shelf = store.shelf, store.isComplete || shelf.jars.contains(where: { $0.month == month }) {
                BeanJarPager(jars: shelf.jars, initialMonth: month)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .paperPage()
        .refreshesBeanShelf()
        // 看完盖好的一罐往回走，是请用户评分的好时候；看的时候不打扰
        .onDisappear { ReviewPromptStore.shared.finishJarViewing() }
    }
}

/// 左右翻的一排罐子，次序和豆架一样从新到旧：往后翻是更早的月份。
private struct BeanJarPager: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar

    /// 架上的罐子，从新到旧。
    let jars: [BeanShelfJar]

    /// 正在看的月份 `YYYYMM`。
    @State private var selection: Int

    /// - Parameters:
    ///   - jars: 架上的罐子，从新到旧。
    ///   - initialMonth: 打开时停在哪个月。
    init(jars: [BeanShelfJar], initialMonth: HomeMonth) {
        self.jars = jars
        _selection = State(initialValue: initialMonth.value)
    }

    var body: some View {
        // 要看的月份不在架上（例如那个月的账删光了）时，停在第一只，也就是这个月的
        let index = jars.firstIndex { $0.id == selection } ?? 0
        let shownID = jars.indices.contains(index) ? jars[index].id : selection
        TabView(selection: Binding(get: { shownID }, set: { selection = $0 })) {
            ForEach(Array(jars.enumerated()), id: \.element.id) { offset, jar in
                Group {
                    // 只备好左右各一罐，月份多时不用一次全读出来
                    if abs(offset - index) <= 1 {
                        BeanJarDetailView(jar: jar)
                            .environment(\.isBeanJarSelected, offset == index)
                    } else {
                        Color.clear
                    }
                }
                .tag(jar.id)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .paperPage()
        .navigationTitle(jars.indices.contains(index) ? title(jars[index].month) : "")
        .navigationBarTitleDisplayMode(.inline)
        .appHaptic(.selection, trigger: selection)
    }

    /// 「2026年11月」。
    private func title(_ month: HomeMonth) -> String {
        month.formatted(locale: locale, calendar: calendar)
    }
}

/// 一个月的罐子：读出这个月的收支，算好小字和分享图要写的内容。
///
/// 单独放一层：翻页、封罐动画只重画里面的 `BeanJarDetailContent`，不用跟着把月报重算一遍。
private struct BeanJarDetailView: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.ledgerCurrencyCode) private var currencyCode

    /// 这个月的收支，写「最大的一笔」「最常记的」用。
    @Query private var transactions: [AccountTransaction]
    /// 自定义分类，解析分类名称。
    @Query private var categories: [BookkeepingCategory]

    /// 豆子的大小看什么，在豆架上选。
    @AppStorage(BeanMeasure.storageKey) private var measure = BeanMeasure.standard

    /// 哪一罐；只用它的月份和是不是这个月，记过账的日子按这里读出的收支算。
    let jar: BeanShelfJar

    /// - Parameter jar: 哪一罐。
    init(jar: BeanShelfJar) {
        self.jar = jar
        let scope = BillReportScope.month(jar.month)
        _transactions = Query(AccountTransaction.bookkeepingEntriesDescriptor(from: scope.startDay, through: scope.endDay))
        _categories = Query()
    }

    var body: some View {
        let text = BillReportText(locale: locale, calendar: calendar, currencyCode: currencyCode)
        let report = BillReportPresentation(
            transactions: transactions,
            scope: .month(jar.month),
            calendar: calendar,
            locale: locale,
            catalog: BookkeepingCategoryCatalog(categories: categories)
        )
        // 刚保存完账时，架上缓存的罐子可能还是旧的；豆子、标题和小字都用这里刚读出的日子
        let liveJar = BeanShelfJar(month: jar.month, days: report.days, isCurrent: jar.isCurrent)
        BeanJarDetailContent(
            jar: liveJar,
            measure: measure,
            content: BillShareContent(report: report, text: text, measure: measure),
            text: text
        )
    }
}

/// 一个月的罐子画出来的样子。
private struct BeanJarDetailContent: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 去月度报告、去记一笔；由根导航提供，取不到时不显示这两个入口。
    @Environment(\.beanShelfNavigation) private var navigation
    /// 是不是正停在这一页；封罐动画等滑到了才播。
    @Environment(\.isBeanJarSelected) private var isSelected
    /// 当前账号的 AI 点数，领封罐送的点数用；预览中没有注入时为 nil。
    @Environment(AIPointsStore.self) private var points: AIPointsStore?
    /// 登录状态；预览中没有注入时为 nil。
    @Environment(AuthStore.self) private var authStore: AuthStore?
    /// 打开登录页；预览中没有注入时为 nil。
    @Environment(SignInPresentation.self) private var signInPresentation: SignInPresentation?
    /// 隐私政策同意状态；离线模式下不请用户登录。预览中没有注入时为 nil，按允许联网处理。
    @Environment(PrivacyAgreementStore.self) private var privacyAgreement: PrivacyAgreementStore?

    /// 哪一罐。
    let jar: BeanShelfJar

    /// 豆子的大小看什么。
    let measure: BeanMeasure

    /// 小字和分享图写什么；没记过账时为 `nil`。
    let content: BillShareContent?

    /// 文案工具，写法和月度报告一致。
    let text: BillReportText

    /// 结余为负的豆子用什么颜色。
    @AppStorage(AmountColorConvention.storageKey) private var convention: AmountColorConvention = .regionDefault()

    /// 封罐动画的进度；1 是封好了的样子。
    @State private var ceremony: CGFloat = 1

    /// 红印落下的次数，用来震一下。
    @State private var stampCount = 0

    /// 封罐动画播完了没有；播完才拿出送的点数，不和动画抢。
    @State private var isCeremonyDone: Bool

    /// 是不是正在领点数；用来拦住重复点击。
    @State private var isClaimingGift = false

    /// 点数到账、没领成时的轻提示。
    @State private var toast: AppToast?

    /// 正在分享的图；不为空时打开分享页。
    @State private var shareContent: BillShareContent?

    /// 大罐子最宽画到多宽，宽屏上不再放大。
    private static let maxSceneWidth: CGFloat = 480
    /// 整张图里露出的上沿和下沿：上面留出悬着的盖子，下面到桌面线。
    private static let sceneTop: CGFloat = 78
    private static let sceneBottom: CGFloat = 418
    /// 封罐动画的时长。
    private static let ceremonyDuration: Double = 1.9
    /// 停在一罐上多久算好好看过，评分弹窗据此判断；比封罐动画长一点。
    private static let jarSeenDelay: Duration = .seconds(3)

    /// - Parameters:
    ///   - jar: 哪一罐。
    ///   - measure: 豆子的大小看什么。
    ///   - content: 小字和分享图写什么；没记过账时为 `nil`。
    ///   - text: 文案工具。
    init(jar: BeanShelfJar, measure: BeanMeasure, content: BillShareContent?, text: BillReportText) {
        self.jar = jar
        self.measure = measure
        self.content = content
        self.text = text
        // 还没播过封罐动画的特别版先开着盖，免得一打开先闪一下封好的样子
        let waitsForCeremony = jar.edition != nil && !BeanJarCeremonyStore.hasPlayed(jar.id)
        _ceremony = State(initialValue: waitsForCeremony ? 0 : 1)
        _isCeremonyDone = State(initialValue: !waitsForCeremony)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                heading
                    .padding(.horizontal, 24)
                    .padding(.top, 8)
                scene(content)
                if dynamicTypeSize.isAccessibilitySize, let content, !jar.isSealed {
                    largeTextNotes(content)
                        .padding(.horizontal, 24)
                        .padding(.top, 20)
                }
                if !jar.days.isEmpty, let navigation {
                    reportLink(text: text) {
                        ReviewPromptStore.shared.discardSeenJar()
                        navigation.openReport(jar.month)
                    }
                        .padding(.horizontal, 24)
                        .padding(.top, 14)
                }
            }
            .padding(.bottom, 24)
            .frame(maxWidth: Self.maxSceneWidth)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom, spacing: 0) { actionBar(content) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("bean-jar-\(jar.id)")
        .appToast($toast)
        .task(id: isSelected && jar.isSealed) { await playCeremonyIfNeeded() }
        .task(id: needsGiftStatus) {
            guard needsGiftStatus, let gift = jar.edition?.gift else { return }
            await points?.refreshJarGift(month: gift.month)
        }
        .task(id: isSelected) {
            // 看过这一罐了，首页那一行不用再提醒
            guard isSelected else { return }
            BeanShelfHomeHint.markJarOpened(jar)
            // 盖好的（或封好的）一罐停下来看了一会儿才算看过，随手翻过去的不算
            guard !jar.days.isEmpty, !jar.isCurrent || jar.isSealed,
                  (try? await Task.sleep(for: Self.jarSeenDelay)) != nil
            else { return }
            ReviewPromptStore.shared.markFinishedJarSeen()
        }
        .appHaptic(.landing, trigger: stampCount)
        .sheet(item: $shareContent) { content in
            BillShareView(content: content)
        }
    }

    // MARK: - 文字

    /// 标题和一句说明。
    private var heading: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(headline)
                .font(.system(.title, design: .serif, weight: .bold))
            Text(caption)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("bean-jar-headline")
    }

    /// 「攒了 26 颗豆。」；活动页是「还差 3 天，贴上封条。」，封好后是「新年第一罐，封好了。」。
    private var headline: String {
        if jar.isSealed { return shelfText.string("bean.shelf.edition.headline") }
        if let daysLeft = jar.daysLeftToSeal { return shelfText.counted("bean.shelf.edition.progress", daysLeft) }
        if jar.days.isEmpty { return shelfText.string("bean.jar.empty.headline") }
        return shelfText.counted("bean.jar.headline", jar.recordedDays)
    }

    /// 标题下面的一句说明。
    private var caption: String {
        if jar.isSealed, let edition = jar.edition {
            return String(
                format: shelfText.string("bean.shelf.edition.caption"),
                locale: locale,
                edition.requiredDays.formatted(.number.locale(locale)),
                jar.recordedDays.formatted(.number.locale(locale))
            )
        }
        if jar.daysLeftToSeal != nil {
            guard let giftStatus, giftStatus.isPromised else { return shelfText.string("bean.shelf.edition.rule") }
            return AccountLocalization.formatted(
                "bean.shelf.edition.rule.gift", value: pointsText(giftStatus.points), locale: locale
            )
        }
        if jar.days.isEmpty { return shelfText.string("bean.jar.empty.caption") }
        // 看结余时有豆子带颜色，这个月的也要先说清楚颜色是什么意思
        if jar.isCurrent, !measure.isBalance { return shelfText.string("bean.jar.current.caption") }
        return shelfText.string("bill.share.caption.\(measure.rawValue)")
    }

    /// 文案工具。
    private var shelfText: BeanShelfText {
        BeanShelfText(locale: locale, calendar: calendar)
    }

    // MARK: - 罐子

    /// 大罐子，按页面宽度放大。
    private func scene(_ content: BillShareContent?) -> some View {
        let height = Self.sceneBottom - Self.sceneTop
        return BeanJarPileReader(request: jar.pile(by: measure)) { beans in
            GeometryReader { proxy in
                let scale = proxy.size.width / BeanJarScene.size.width
                BeanJarScene(
                    beans: beans,
                    palette: .app(convention),
                    marksLargest: marksLargest && measure.marksLargestInRed,
                    closure: jar.closure,
                    side: side(content),
                    ceremony: ceremony,
                    scale: scale
                )
                .offset(y: -Self.sceneTop * scale)
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            }
        }
        .aspectRatio(BeanJarScene.size.width / height, contentMode: .fit)
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText(content))
        .accessibilityAddTraits(.isImage)
        .accessibilityIdentifier("bean-jar-scene")
    }

    /// 普通罐子标出最大的一颗；活动页和特别版不标，红色只留给封条上的印。
    private var marksLargest: Bool {
        !jar.isSealed && jar.daysLeftToSeal == nil
    }

    /// 罐子右边写什么。超大字号时小字改排到罐子下面。
    private func side(_ content: BillShareContent?) -> BeanJarScene.Side {
        if let edition = jar.edition, jar.isSealed || jar.daysLeftToSeal != nil {
            return .tally(days: jar.recordedDays, total: edition.requiredDays)
        }
        guard let content, !dynamicTypeSize.isAccessibilitySize else { return .none }
        return content.side(marksLargest: true, showsAmounts: true)
    }

    /// 超大字号时排在罐子下面的几条小字。
    private func largeTextNotes(_ content: BillShareContent) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(content.notes(marksLargest: true, showsAmounts: true), id: \.label) { note in
                VStack(alignment: .leading, spacing: 2) {
                    Text(note.label)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text(note.value)
                        .font(.system(.body, design: .serif, weight: .semibold))
                    if let detail = note.detail {
                        Text(detail.text)
                            .font(.system(.body, design: .serif, weight: .semibold))
                            .foregroundStyle(largeTextColor(of: detail.style))
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// 超大字号时说明那一行的颜色，和罐子旁边的小字一致；不标出最大一颗时红色只留给封条上的印，改用墨色。
    private func largeTextColor(of style: BeanJarScene.Note.Detail.Style) -> Color {
        let palette = BeanJarPalette.app(convention)
        if style == .marked && !marksLargest {
            return palette.color(of: .strong)
        }
        return palette.color(of: style)
    }

    /// 读屏念的罐子：活动念记了几天，其余念小字上写的。
    private func accessibilityText(_ content: BillShareContent?) -> String {
        if let edition = jar.edition, jar.isSealed || jar.daysLeftToSeal != nil {
            return String(
                format: shelfText.string("bean.shelf.edition.days.spoken"),
                locale: locale,
                min(jar.recordedDays, edition.requiredDays).formatted(.number.locale(locale)),
                edition.requiredDays.formatted(.number.locale(locale))
            )
        }
        return content?.accessibilityText(marksLargest: true, showsAmounts: true) ?? headline
    }

    // MARK: - 去处

    /// 「看 11月 的报告 ›」。
    private func reportLink(text: BillReportText, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text(text.format("bean.jar.report", text.monthTitle(jar.month)))
                        .font(.system(.callout, design: .serif, weight: .semibold))
                    Spacer(minLength: 8)
                    LedgerChevron()
                }
                .frame(minHeight: 48)
                HandDrawnRule(seed: UInt64(jar.id))
                    .stroke(Color.primary.opacity(0.18), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                    .frame(height: 3)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("bean-jar-report")
    }

    /// 页底的按钮：活动还没记满、这个月还没有豆时是「记一笔」，其余是「分享」。
    /// 封好的特别版还有点数没领时，「收下 100 点」在上、「分享」在下；没登录时反过来，不拿登录挡着分享。
    @ViewBuilder
    private func actionBar(_ content: BillShareContent?) -> some View {
        if let content, jar.daysLeftToSeal == nil {
            VStack(spacing: 4) {
                if let claimablePoints {
                    claimButton(claimablePoints)
                    secondaryButton("bill.share.title", identifier: "bean-jar-share") { shareContent = content }
                } else {
                    Button(shelfText.string("bill.share.title")) { shareContent = content }
                        .buttonStyle(OnboardingPrimaryButtonStyle())
                        .accessibilityIdentifier("bean-jar-share")
                    if offersGiftSignIn {
                        secondaryButton("bean.jar.gift.signIn", identifier: "bean-jar-gift-sign-in") {
                            ReviewPromptStore.shared.discardSeenJar()
                            signInPresentation?.present(reason: .jarGift)
                        }
                    }
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: claimablePoints)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: offersGiftSignIn)
            .ledgerBottomBar()
        } else if jar.isCurrent, let navigation {
            Button(shelfText.string("expense.entry.action")) {
                ReviewPromptStore.shared.discardSeenJar()
                navigation.openEntry()
            }
                .buttonStyle(OnboardingPrimaryButtonStyle())
                .accessibilityIdentifier("bean-jar-add-entry")
                .ledgerBottomBar()
        }
    }

    /// 主按钮下面的一个文字按钮。
    private func secondaryButton(_ key: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(shelfText.string(key))
                .font(.body.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }

    // MARK: - 封好送的点数

    /// 封好这一罐送的点数的状态；没有活动、没登录、还没查到时为 `nil`。
    /// 登录失效自动退出后，`AIPointsStore` 里可能还留着上一个账号的状态，所以这里要再看一次登录态。
    private var giftStatus: AIJarGiftStatus? {
        guard authStore?.isAuthenticated == true, let gift = jar.edition?.gift else { return nil }
        return points?.jarGiftStatus(month: gift.month)
    }

    /// 现在能收下几点：罐子封好、动画播完、还没领过；其余为 `nil`。
    private var claimablePoints: Int? {
        guard jar.isSealed, isCeremonyDone, let giftStatus, giftStatus.isClaimable else { return nil }
        return giftStatus.points
    }

    /// 要不要请没登录的人去登录领取。
    /// 离线模式（未同意隐私政策）下不请登录：`AuthStore.signIn` 此时直接返回，点了没反应。
    private var offersGiftSignIn: Bool {
        guard jar.isSealed,
              isCeremonyDone,
              privacyAgreement?.allowsNetwork ?? true,
              signInPresentation != nil,
              authStore?.isAuthenticated == false
        else { return false }
        return jar.edition?.gift.isAvailable(calendar: calendar) == true
    }

    /// 要不要查这份点数：停在活动的罐子上、登录了才查；中途去登录，回来时再查。
    private var needsGiftStatus: Bool {
        isSelected && (jar.isSealed || jar.daysLeftToSeal != nil) && authStore?.isAuthenticated == true
    }

    /// 「收下 100 点 AI 点数」。
    private func claimButton(_ claimable: Int) -> some View {
        Button {
            Task { await claimGift() }
        } label: {
            if isClaimingGift {
                ProgressView().tint(Color(.onAccent))
            } else {
                Text(AccountLocalization.formatted("bean.jar.gift.claim", value: pointsText(claimable), locale: locale))
            }
        }
        .buttonStyle(OnboardingPrimaryButtonStyle(isLoading: isClaimingGift))
        .disabled(isClaimingGift)
        .accessibilityIdentifier("bean-jar-gift-claim")
    }

    /// 收下点数，到账和没领成都说一声。
    private func claimGift() async {
        guard !isClaimingGift, let points, let gift = jar.edition?.gift else { return }
        isClaimingGift = true
        defer { isClaimingGift = false }
        switch await points.claimJarGift(month: gift.month) {
        case let .success(claimed):
            toast = .success(AccountLocalization.formatted("bean.jar.gift.done", value: pointsText(claimed), locale: locale))
        case .failure:
            toast = .error(shelfText.string("announcement.gift.failed"))
        }
    }

    /// 点数按界面语言写。
    private func pointsText(_ value: Int) -> String {
        value.formatted(.number.locale(locale))
    }

    // MARK: - 封罐

    /// 特别版第一次被看到时播一遍封罐；每个活动只播一次，开了「减弱动态效果」时直接是封好的样子。
    /// 动画真正开始时才记为播过，开始前就离开的话下次还会播。
    private func playCeremonyIfNeeded() async {
        guard isSelected, jar.isSealed else { return }
        guard !BeanJarCeremonyStore.hasPlayed(jar.id) else {
            ceremony = 1
            isCeremonyDone = true
            return
        }
        guard !reduceMotion else {
            BeanJarCeremonyStore.markPlayed(jar.id)
            ceremony = 1
            isCeremonyDone = true
            stampCount += 1
            return
        }
        ceremony = 0
        // 等推入页面的动画停下来，先看清开着盖的罐子
        do {
            try await Task.sleep(for: .milliseconds(700))
        } catch {
            return
        }
        BeanJarCeremonyStore.markPlayed(jar.id)
        withAnimation(.linear(duration: Self.ceremonyDuration)) { ceremony = 1 }
        // 红印盖到纸上的那一刻震一下
        try? await Task.sleep(for: .milliseconds(Int(Self.ceremonyDuration * 1000) - 60))
        guard !Task.isCancelled else { return }
        stampCount += 1
        isCeremonyDone = true
    }
}

/// 封罐动画播过没有，按活动月份记在这台设备上。
enum BeanJarCeremonyStore {
    /// 存储键。
    static let key = "beanShelf.ceremony.playedMonths"

    /// 这一罐的封罐动画播过没有。
    ///
    /// - Parameters:
    ///   - month: 活动月份 `YYYYMM`。
    ///   - defaults: 存储，测试传入隔离的实例。
    static func hasPlayed(_ month: Int, defaults: UserDefaults = .standard) -> Bool {
        (defaults.array(forKey: key) as? [Int] ?? []).contains(month)
    }

    /// 记下这一罐播过了。
    ///
    /// - Parameters:
    ///   - month: 活动月份 `YYYYMM`。
    ///   - defaults: 存储，测试传入隔离的实例。
    static func markPlayed(_ month: Int, defaults: UserDefaults = .standard) {
        guard !hasPlayed(month, defaults: defaults) else { return }
        defaults.set((defaults.array(forKey: key) as? [Int] ?? []) + [month], forKey: key)
    }
}

// MARK: - 去别的页面

/// 豆架里去月度报告、去记一笔的动作：由持有导航路径的根导航提供。点开一罐可能在「我的」，也可能在记账页，各自知道怎么走。
struct BeanShelfNavigationAction {
    /// 打开某个月的月度报告。
    let openReport: (HomeMonth) -> Void

    /// 打开记一笔。
    let openEntry: () -> Void
}

/// 这一页的罐子是不是正停在屏幕上的环境键。
private nonisolated struct BeanJarSelectedKey: EnvironmentKey {
    static var defaultValue: Bool { false }
}

/// `BeanShelfNavigationAction` 的环境键。
private nonisolated struct BeanShelfNavigationKey: EnvironmentKey {
    static var defaultValue: BeanShelfNavigationAction? { nil }
}

extension EnvironmentValues {
    /// 左右翻的罐子里，这一页是不是正停在屏幕上。
    fileprivate nonisolated var isBeanJarSelected: Bool {
        get { self[BeanJarSelectedKey.self] }
        set { self[BeanJarSelectedKey.self] = newValue }
    }

    /// 豆架里去别的页面的动作；「我的」和记账两个 Tab 里有值，别处为 `nil`。
    nonisolated var beanShelfNavigation: BeanShelfNavigationAction? {
        get { self[BeanShelfNavigationKey.self] }
        set { self[BeanShelfNavigationKey.self] = newValue }
    }
}
