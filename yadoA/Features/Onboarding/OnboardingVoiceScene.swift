import SwiftUI

/// 「说一句，就记好了」：豆子按住麦克风，说一句话，两笔账写到今天那一栏里。
///
/// 全程是脚本：不录音、不联网、不写入账本。流水行直接用首页的行，按住说话、语音卡片和结果提示与语音记账同一种样子，
/// 和真正用起来一样。日期下面的横线由墨线画，这里只留出位置。
struct OnboardingVoiceScene: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 剧本。
    let director: OnboardingDirector

    var body: some View {
        ZStack(alignment: .topLeading) {
            ledger
                .padding(.horizontal, 22)
                .padding(.top, 12)

            VStack(spacing: 16) {
                Spacer(minLength: 0)
                if director.isVoiceCardVisible {
                    voiceCard
                        .transition(.opacity.combined(with: .offset(y: reduceMotion ? 0 : 16)))
                }
                // 出现时只淡入、不位移：豆子要落在图标上，位置得从一开始就是准的；
                // 放完后往下挪着淡出，变成底部的「继续」（见 `OnboardingVoiceAsk`）
                microphone
                    .opacity(isMicShown ? 1 : 0)
                    .offset(y: micDrop)
            }
            // 卡片出现之前也占满整个画布，麦克风从一开始就在正中，不会等卡片出来再挪位置
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 16)
            .padding(.bottom, OnboardingStageMetrics.size.height - 546)
        }
    }

    /// 「按住说话」是否显示；停下来问权限时让给底部的「继续」。
    private var isMicShown: Bool {
        director.isMicVisible && !director.isAskVisible
    }

    /// 「按住说话」往下挪多远；变成底部的「继续」时才挪。
    private var micDrop: CGFloat {
        director.isAskVisible ? director.askDrop : 0
    }

    /// 示例账本：一个“今天”的日期标题，下面是流水行，写法与首页明细相同。
    private var ledger: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(text("onboarding.sample.today"))
                    .font(.system(.callout, design: .serif, weight: .medium))
                Spacer()
                OnboardingSampleBadge()
            }
            // 横线在画布里固定的高度，由墨线画出来
            .frame(height: 24, alignment: .top)
            .padding(.bottom, 6)
            .opacity(director.isDayVisible ? 1 : 0)

            VStack(alignment: .leading, spacing: 0) {
                ForEach(director.rows) { row in
                    let mark = director.marks[row.id]
                    HomeOverviewRowContent(row: row, mark: mark?.kind, markToken: mark?.token)
                        .padding(.vertical, 9)
                        .background(alignment: .bottom) {
                            HandDrawnRule(seed: row.id.handDrawnSeed)
                                .stroke(Color.primary.opacity(0.16), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                                .frame(height: 3)
                                .opacity(row.id == director.rows.last?.id ? 0 : 1)
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            // 新的一行从横线底下长出来，不从日期上面穿过
            .clipped()
        }
    }

    /// 语音卡片：与记账页上的卡片同一种玻璃底，用户的话靠右，结果靠左。
    private var voiceCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(text("voice.conversation.title"), systemImage: "waveform")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                .symbolEffect(.variableColor.iterative, isActive: director.isListening && !reduceMotion)

            transcriptBubble
                .frame(maxWidth: .infinity, alignment: .trailing)

            if let summary = director.summary {
                Text(summary)
                    .font(.subheadline.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                    // 卡片先长高，字再出来
                    .transition(.opacity.animation(.easeOut(duration: 0.25).delay(reduceMotion ? 0 : 0.2)))
            }
        }
        .padding(14)
        .floatingGlassSurface(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    /// 用户说的那句话：识别时逐字出现，正在记的那一段标成账本红。
    private var transcriptBubble: some View {
        let segments = OnboardingSamples.sentenceSegments(locale: locale)
        let separator = text("onboarding.voice.separator")
        var remaining = director.transcriptLength
        var sentence = Text(verbatim: "")
        for (index, segment) in segments.enumerated() {
            let piece = index < segments.count - 1 ? segment + separator : segment
            let visible = String(piece.prefix(max(0, remaining)))
            remaining -= piece.count
            let isActive = director.activeSegment == index
            sentence = sentence + Text(visible)
                .foregroundStyle(isActive ? Color(.ledgerRed) : Color.primary)
        }
        return sentence
            .font(.body)
            // 只换颜色，不做字形过渡，免得整句闪一下
            .contentTransition(.identity)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .conversationBubble(.user, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    /// 按住说话：和这台设备上真正的麦克风一个样子，Tab Bar 上方的一条，或一颗圆按钮。
    @ViewBuilder
    private var microphone: some View {
        if VoiceMicPlacement.usesTabBarAccessory {
            HStack(spacing: 8) {
                microphoneIcon
                Text(text(director.isListening ? "voice.mic.releaseToSend" : "voice.mic.holdHint"))
                    .lineLimit(1)
                    // 按下后文字变长变短，图标位置不能动，豆子正按在上面
                    .fixedSize()
                    .frame(width: Self.micTitleWidth(locale: locale), alignment: .leading)
            }
            .font(.body.weight(.semibold))
            .foregroundStyle(director.isListening ? Color.accentColor : Color.primary)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .floatingGlassSurface(in: Capsule())
            .padding(.horizontal, 4)
        } else {
            microphoneIcon
                .font(.title2.weight(.semibold))
                .foregroundStyle(director.isListening ? Color(.onAccent) : Color.primary)
                .frame(width: VoiceMicButton.size, height: VoiceMicButton.size)
                .background(Circle().fill(Color.accentColor.opacity(director.isListening ? 1 : 0)))
                .floatingGlassSurface(in: Circle())
        }
    }

    /// 麦克风图标；排好版后把位置报给剧本，豆子落在它上面。
    private var microphoneIcon: some View {
        Image(systemName: "mic.fill")
            .opacity(director.isListening ? 0 : 1)
            .onGeometryChange(for: CGPoint.self) { proxy in
                let frame = proxy.frame(in: .named(OnboardingStageMetrics.coordinateSpace))
                return CGPoint(x: frame.midX, y: frame.midY)
            } action: { center in
                director.micCenter = center
            }
    }

    /// 「按住说话」这几个字的宽度，17 点半粗。
    private static func micTitleWidth(locale: Locale) -> CGFloat {
        let title = AccountLocalization.string("voice.mic.holdHint", locale: locale) as NSString
        return title.size(withAttributes: [.font: UIFont.systemFont(ofSize: 17, weight: .semibold)]).width.rounded(.up)
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 「说一句，就记好了」的示例账目：午饭 32、打车 28。
enum OnboardingSamples {
    /// 新增提示从行出现到对勾写完的时长，单位为秒：首页行先等 0.45 秒再用 0.4 秒写对勾。
    static let tickLanding = 0.85

    /// 示例句按动作分成的两段：午饭、打车。
    static func sentenceSegments(locale: Locale) -> [String] {
        ["onboarding.voice.segment.lunch", "onboarding.voice.segment.taxi"].map { text($0, locale) }
    }

    /// 几段连成的一整句。
    static func sentence(_ segments: [String], locale: Locale) -> String {
        segments.joined(separator: text("onboarding.voice.separator", locale))
    }

    /// 新记的午饭，微信付。
    static func lunchRow(locale: Locale, currencyCode: String) -> HomeOverviewRowPresentation {
        row(
            id: lunchID, category: .dining, noteKey: "onboarding.sample.lunch", amount: 32,
            locale: locale, currencyCode: currencyCode
        )
    }

    /// 新记的打车。
    static func taxiRow(locale: Locale, currencyCode: String) -> HomeOverviewRowPresentation {
        row(
            id: taxiID, category: .transportation, noteKey: "onboarding.sample.taxi", amount: 28,
            locale: locale, currencyCode: currencyCode
        )
    }

    /// 结果提示里的两笔变更，按执行顺序排列。
    static func summaryItems(locale: Locale, currencyCode: String) -> [VoiceSessionSummary.Item] {
        [
            .init(
                kind: .created, label: text("onboarding.sample.lunch", locale),
                formattedAmount: currency(32, locale: locale, currencyCode: currencyCode)
            ),
            .init(
                kind: .created, label: text("onboarding.sample.taxi", locale),
                formattedAmount: currency(28, locale: locale, currencyCode: currencyCode)
            ),
        ]
    }

    /// 按账本币种格式化的示例金额。
    static func currency(_ amount: Decimal, locale: Locale, currencyCode: String) -> String {
        amount.formattedCurrency(locale: locale, currencyCode: currencyCode)
    }

    /// 生成一行首页流水：与真实首页一致，主行是备注、副行是分类，支出金额带负号。
    private static func row(
        id: UUID,
        category: ExpenseCategory,
        noteKey: String,
        amount: Decimal,
        locale: Locale,
        currencyCode: String
    ) -> HomeOverviewRowPresentation {
        let item = BookkeepingCategoryCatalog.presets.resolvedItem(direction: .expense, key: category.rawValue)
        let lines = BookkeepingEntryLines(note: text(noteKey, locale), categoryTitle: item.title(locale: locale))
        let formattedAmount = currency(-amount, locale: locale, currencyCode: currencyCode)
        return HomeOverviewRowPresentation(
            id: id,
            title: lines.title,
            symbolName: item.symbolName,
            formattedAmount: formattedAmount,
            subtitle: lines.subtitle,
            accessibilityLabel: [lines.title, lines.subtitle, formattedAmount].compactMap { $0 }.joined(separator: ", ")
        )
    }

    private static func text(_ key: String, _ locale: Locale) -> String {
        AccountLocalization.string(key, locale: locale)
    }

    // 固定标识，每次演示的手绘笔迹都一样
    private static let lunchID = UUID(uuidString: "6F1D2C6E-0000-4000-8000-0000000001C4")!
    private static let taxiID = UUID(uuidString: "6F1D2C6E-0000-4000-8000-00000000074A")!
}
