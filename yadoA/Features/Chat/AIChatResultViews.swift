import SwiftUI

/// 结果纸条上能做的事；历史记录里只有打开详情。
struct AIChatResultActions {
    /// 打开一行改动的详情。
    let open: (AIChatChangeSnapshot) -> Void

    /// 撤销这一轮；不能撤销时为 `nil`。
    var undo: (() -> Void)?

    /// 确认一行的账户，返回是否成功；不能就地确认时为 `nil`，点待确认改为打开详情。
    var confirmAccount: ((AIChatChangeSnapshot, UUID) -> Bool)?

    /// 读取可以选的账户。
    var accountOptions: () -> [VoiceAccountOption] = { [] }

    /// 新建一行建议的分类并把这笔移过去，返回是否成功；不能就地新建时为 `nil`，不显示新建按钮。
    var createSuggestedCategory: ((AIChatChangeSnapshot) -> Bool)?
}

/// 一轮的结果：有改动时是一张纸条，查账时是大数字加分布图，其余是一段文字；模型说的话可以长按选中拷贝。
///
/// AI 写的内容（回复、追问、查账卡片、用模型原话做标题的纸条）下面会加一行「由 AI 生成」标注；同一行右边是赞和踩。
struct AIChatTurnResultView: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 赞踩；预览、测试没有注入时为 nil，不显示。
    @Environment(AIFeedbackStore.self) private var feedback: AIFeedbackStore?

    /// 这一轮的展示内容。
    let snapshot: AIChatTurnSnapshot

    /// 这一轮是否处理完了。
    let isFinished: Bool

    /// 是否是模型的追问；用标题字号，让人知道该接话了。
    let isQuestion: Bool

    /// 是否播放入场动效；只有刚发生的一轮才播，翻历史时全部静止。
    let animatesEntrance: Bool

    /// 仍然存在的流水和账户；找不到的行置灰，不能点开。
    let existingTargetIDs: Set<UUID>

    /// 纸条上能做的事。
    let actions: AIChatResultActions

    /// 入场动效播完。
    let onEntranceFinished: () -> Void

    /// 结果是否已经全部摆好：下面的「由 AI 生成」和赞踩这时才出现。
    ///
    /// 刚发生的一轮要等回复淡入或纸条逐行写完：写完时聊天页会把这一轮从入场集合里移除，`animatesEntrance` 随之变为 `false`，不用另存状态。
    /// 失败提示文字不播淡入、不会触发入场结束回调，所以不算在等待里。
    /// 只有查账卡片、没有文字和改动的一轮同样不会触发入场结束回调，所以不等，标注和卡片一起出现。
    private var isSettled: Bool {
        let waitsForEntrance = animatesEntrance
            && (!snapshot.changes.isEmpty || (snapshot.resultText != nil && !snapshot.isFailed))
        return isFinished && !waitsForEntrance
    }

    /// 是否在结果下面标「由 AI 生成」：结果摆好了，并且界面上有 AI 写的内容（模型原话，或查账卡片；查账卡片在失败轮次也会显示，同样要标）。
    private var showsAIGeneratedLabel: Bool {
        isSettled && (AIChatCopy.showsModelText(in: snapshot, locale: locale) || snapshot.insight != nil)
    }

    var body: some View {
        let mark = isSettled ? feedback?.mark(for: snapshot.id) : nil
        let showsFooter = showsAIGeneratedLabel || mark != nil
        VStack(alignment: .leading, spacing: 10) {
            if !snapshot.changes.isEmpty {
                AIChatResultSlip(
                    snapshot: snapshot,
                    isFinished: isFinished,
                    animatesEntrance: animatesEntrance,
                    existingTargetIDs: existingTargetIDs,
                    actions: actions,
                    mark: mark,
                    onEntranceFinished: onEntranceFinished
                )
            } else if let resultText = snapshot.resultText {
                AIChatRevealText(
                    text: resultText,
                    animates: animatesEntrance && !snapshot.isFailed,
                    onFinished: onEntranceFinished
                )
                .font(isQuestion ? Font.system(.title3, design: .serif).weight(.semibold) : Font.body)
                .foregroundStyle(snapshot.isFailed ? Color(.ledgerRed) : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
                .conversationTextSelection()
            }
            if isFinished, let insight = snapshot.insight {
                AIChatInsightCard(insight: insight, animatesEntrance: animatesEntrance)
            }
            // 标注放在正文、纸条和卡片之外：不进可选中的文字，也不放进卡片（卡片自带标识，会盖掉里面的标识）；有卡片时只在卡片下面出现一次
            if let mark {
                AIFeedbackFooter(
                    showsAIGeneratedLabel: showsAIGeneratedLabel, mark: mark, reasons: snapshot.feedbackReasons
                )
                .transition(.opacity)
            } else if showsAIGeneratedLabel {
                AIGeneratedLabel()
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: showsFooter)
    }
}

// MARK: - 结果纸条

/// 结果纸条：逐行写入，全部写完才在标题后点上红色句号。撤销时用红笔逐行划掉。
///
/// 聊天页和一级页面上的语音会话卡片共用这一张，两边的结果长得一样、点法一样：点行看详情，点红色虚线的待确认就地改。
struct AIChatResultSlip: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 这一轮的展示内容。
    let snapshot: AIChatTurnSnapshot

    /// 这一轮是否处理完了。
    let isFinished: Bool

    /// 是否播放入场动效。
    let animatesEntrance: Bool

    /// 仍然存在的流水和账户。
    let existingTargetIDs: Set<UUID>

    /// 纸条上能做的事。
    let actions: AIChatResultActions

    /// 这一轮的赞踩：点踩后选了哪里不对，就在纸条上圈出来；首页的会话卡片没有赞踩，不传。
    var mark: AIFeedbackMark?

    /// 入场动效播完。
    let onEntranceFinished: () -> Void

    /// 已经写出的行数。
    @State private var revealedCount = 0

    /// 句号是否已经点上。
    @State private var isPeriodShown = false

    /// 正在选账户的一行。
    @State private var pickingChangeID: UUID?

    /// 可以选的账户；展开时读一次。
    @State private var accountOptions: [VoiceAccountOption] = []

    /// 就地改失败时的提示文案 key：确认账户或新建分类没成功；没有失败时为 `nil`。
    @State private var failureKey: String?

    /// 要显示的行。
    private var visibleChanges: ArraySlice<AIChatChangeSnapshot> {
        animatesEntrance ? snapshot.changes.prefix(revealedCount) : snapshot.changes[...]
    }

    /// 入场动效依赖的内容变化。
    private struct RevealKey: Equatable {
        let count: Int
        let isFinished: Bool
        let animates: Bool
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ForEach(Array(visibleChanges.enumerated()), id: \.element.id) { index, change in
                if index > 0 {
                    Divider()
                }
                row(change, index: index)
                    .transition(
                        reduceMotion ? AnyTransition.opacity : AnyTransition.opacity.combined(with: .offset(x: -14))
                    )
            }
            if let failureKey {
                Text(AccountLocalization.string(failureKey, locale: locale))
                    .font(.caption)
                    .foregroundStyle(Color(.ledgerRed))
                    .padding(.vertical, 4)
            }
            if let undo = actions.undo, !snapshot.isUndone, isFinished {
                Button {
                    AppHaptics.play(.restore)
                    undo()
                } label: {
                    Label(AccountLocalization.string("voice.turn.undo", locale: locale), systemImage: "arrow.uturn.backward")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(minHeight: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("voice-undo")
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.paperSurface), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        }
        .task(id: RevealKey(count: snapshot.changes.count, isFinished: isFinished, animates: animatesEntrance)) {
            await reveal()
        }
    }

    /// 标题：短标题后面跟红色句号；模型自己说的话照常显示全文。
    @ViewBuilder
    private var header: some View {
        if let headline = AIChatCopy.slipHeadline(for: snapshot, locale: locale) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(headline)
                    .font(.system(.title3, design: .serif).weight(.semibold))
                    .contentTransition(.opacity)
                Circle()
                    .fill(snapshot.isUndone ? Color.secondary : Color(.ledgerRed))
                    .frame(width: 6, height: 6)
                    .opacity(isPeriodVisible ? 1 : 0)
                    .scaleEffect(isPeriodVisible ? 1 : 0.4)
                    .accessibilityHidden(true)
            }
            .padding(.bottom, 4)
        } else if let resultText = snapshot.resultText {
            Text(resultText)
                .font(.subheadline.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
                .conversationTextSelection()
                .padding(.bottom, 6)
        }
    }

    /// 句号是否显示：这一轮处理完、所有行都写出来之后。
    private var isPeriodVisible: Bool {
        isFinished && (!animatesEntrance || isPeriodShown)
    }

    /// 一行改动。
    private func row(_ change: AIChatChangeSnapshot, index: Int) -> some View {
        AIChatChangeRow(
            change: change,
            isUndone: snapshot.isUndone,
            strikeDelay: Double(index) * 0.18,
            isAvailable: !snapshot.isUndone
                && change.kind != .deleted
                && change.targetID.map { existingTargetIDs.contains($0) } == true,
            isPicking: pickingChangeID == change.id,
            accountOptions: accountOptions,
            canCreateSuggestedCategory: actions.createSuggestedCategory != nil,
            // 一次记了好几笔时分不清错的是哪一笔，不圈；撤销后整行已经划掉，也不圈
            mark: snapshot.changes.count == 1 && !snapshot.isUndone ? mark : nil,
            onOpen: {
                // 点下去轻轻一下，和按下时的底色一起告诉用户这一行是能点的
                AppHaptics.play(.selection)
                actions.open(change)
            },
            onTapInferred: { tapInferred(change) },
            onPickAccount: { pick($0, for: change) },
            onCreateSuggestedCategory: { createSuggestedCategory(for: change) }
        )
    }

    /// 新建建议的分类并把这笔移过去。
    private func createSuggestedCategory(for change: AIChatChangeSnapshot) {
        guard let create = actions.createSuggestedCategory else { return }
        let isCreated = create(change)
        failureKey = isCreated ? nil : "voice.chat.category.failed"
        AppHaptics.play(isCreated ? .selection : .error)
    }

    /// 点待确认：账户就地选，其他字段到详情页改。
    private func tapInferred(_ change: AIChatChangeSnapshot) {
        guard actions.confirmAccount != nil, change.inferredFields.contains(VoiceInferredField.account.rawValue) else {
            actions.open(change)
            return
        }
        failureKey = nil
        accountOptions = actions.accountOptions()
        withAnimation(reduceMotion ? nil : .spring(duration: 0.35, bounce: 0.2)) {
            pickingChangeID = pickingChangeID == change.id ? nil : change.id
        }
    }

    /// 选好账户。
    private func pick(_ option: VoiceAccountOption, for change: AIChatChangeSnapshot) {
        guard let accountID = UUID(uuidString: option.id), let confirm = actions.confirmAccount else { return }
        let isConfirmed = confirm(change, accountID)
        failureKey = isConfirmed ? nil : "voice.chat.pick.failed"
        AppHaptics.play(isConfirmed ? .selection : .error)
        withAnimation(reduceMotion ? nil : .spring(duration: 0.35, bounce: 0.2)) {
            pickingChangeID = nil
        }
    }

    /// 逐行写出，全部写完且这一轮处理完时点上句号。
    private func reveal() async {
        guard animatesEntrance else { return }
        guard !reduceMotion else {
            revealedCount = snapshot.changes.count
            if isFinished {
                isPeriodShown = true
                onEntranceFinished()
            }
            return
        }
        while revealedCount < snapshot.changes.count {
            withAnimation(.spring(duration: 0.42, bounce: 0.25)) {
                revealedCount += 1
            }
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled else { return }
        }
        guard isFinished else { return }
        withAnimation(.easeOut(duration: 0.3)) {
            isPeriodShown = true
        }
        onEntranceFinished()
    }
}

/// 纸条上的一行：图标、名称、说明和金额。点行看详情，按下时铺一层底色；点下方红色虚线的待确认可以就地改。
private struct AIChatChangeRow: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 这一行的内容。
    let change: AIChatChangeSnapshot

    /// 所在轮次是否已撤销。
    let isUndone: Bool

    /// 撤销时这一行晚多久开始划，几行错开落笔。
    let strikeDelay: Double

    /// 是否可以点开详情。
    let isAvailable: Bool

    /// 是否展开了账户候选。
    let isPicking: Bool

    /// 可以选的账户。
    let accountOptions: [VoiceAccountOption]

    /// 能否就地新建建议的分类；历史记录、已撤销或正在处理下一句时不能。
    let canCreateSuggestedCategory: Bool

    /// 这一轮的赞踩，选了哪里不对就圈哪里；不圈时为 nil。
    let mark: AIFeedbackMark?

    /// 打开详情。
    let onOpen: () -> Void

    /// 点待确认。
    let onTapInferred: () -> Void

    /// 选了一个账户。
    let onPickAccount: (VoiceAccountOption) -> Void

    /// 点了新建建议的分类。
    let onCreateSuggestedCategory: () -> Void

    /// 划掉的笔迹写到哪里。
    @State private var strikeProgress: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // 整行是一个按钮，按下时铺一层底色；待确认放在按钮外面，点它不会打开详情
            Button {
                if isAvailable { onOpen() }
            } label: {
                mainLine
            }
            .buttonStyle(AIChatChangeRowButtonStyle(isEnabled: isAvailable))
            .accessibilityHint(Text(verbatim: accessibilityHintText ?? ""))
            .disabled(!isAvailable)
            .overlay {
                AIChatHandStrike()
                    .trim(from: 0, to: strikeProgress)
                    .stroke(Color(.ledgerRed), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                    .frame(height: 12)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            if let inferred, !isUndone {
                Button(action: onTapInferred) {
                    Text(inferred)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .padding(.bottom, 1.5)
                        .overlay(alignment: .bottom) { AIChatDashedLine() }
                        .frame(minHeight: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // 与上面的名称、说明左对齐：图标 32 加间距 10
                .padding(.leading, 42)
                .accessibilityIdentifier("voice-chat-inferred")
            }
            if isPicking {
                LedgerFlowLayout(spacing: 6) {
                    ForEach(accountOptions.filter(\.isActive), id: \.id) { option in
                        Button(option.name) { onPickAccount(option) }
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.capsule)
                            .controlSize(.small)
                            .tint(option.name == change.accountName ? Color.accentColor : Color.secondary)
                    }
                }
                .padding(.leading, 42)
                .padding(.top, 4)
                .transition(.opacity.combined(with: .move(edge: .top)))
                .accessibilityIdentifier("voice-chat-account-picks")
            }
            if let suggestedCategoryTitle, !isUndone {
                // 和账户候选一样的小胶囊：点一下就建好分类、这笔移过去，不用离开对话
                Button(action: onCreateSuggestedCategory) {
                    Label(suggestedCategoryTitle, systemImage: "plus")
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .tint(Color.secondary)
                .padding(.leading, 42)
                .padding(.top, 2)
                .accessibilityIdentifier("voice-chat-create-category")
            }
        }
        .padding(.vertical, 8)
        .onAppear {
            // 历史记录里已撤销的直接显示划好的样子
            if isUndone { strikeProgress = 1 }
        }
        .onChange(of: isUndone) { _, undone in
            guard undone else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.36).delay(strikeDelay)) {
                strikeProgress = 1
            }
        }
    }

    /// 一行的主体：图标、动作和名称、说明、金额与行尾箭头；不可用时箭头留出占位，各行金额仍然对齐。
    private var mainLine: some View {
        HStack(spacing: 10) {
            Image(systemName: change.symbolName ?? "questionmark")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 32, height: 32)
                .background(Color.accentColor.opacity(0.08), in: Circle())
                .accessibilityHidden(true)
                // 纸条上没写分类的名字，图标就是分类
                .aiFeedbackRing(change.isEntry ? mark : nil, for: [.category])
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if let action {
                        Text(action)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(change.kind == .deleted ? Color(.ledgerRed) : Color.secondary)
                    }
                    Text(change.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                }
                if let transactionDay = change.transactionDay {
                    AIChatEntryDetail(transactionDay: transactionDay, accountName: change.accountName, mark: mark)
                } else if let detail = change.accountDetail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let amount = change.formattedAmount {
                Text(amount)
                    .font(.system(.body, design: .serif).monospacedDigit())
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    // 金额不带正负号，收支弄反了也圈这里
                    .aiFeedbackRing(mark, for: [.amount, .direction], outset: CGSize(width: 8, height: 5))
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 14)
                .opacity(isAvailable ? 1 : 0)
                .accessibilityHidden(true)
        }
        .opacity(isUndone ? 0.45 : 1)
        .accessibilityElement(children: .combine)
    }

    /// 读屏提示：说明点这一行会打开流水详情、账户详情、周期记账列表还是订阅列表；不可用或已删除的行没有提示。
    private var accessibilityHintText: String? {
        guard isAvailable else { return nil }
        let key: String? = switch change.kind {
        case .created, .updated: "voice.change.transaction.hint"
        case .account: "voice.change.account.hint"
        case .recurring: "voice.change.recurring.hint"
        case .subscription: "voice.change.subscription.hint"
        case .deleted: nil
        }
        return key.map { AccountLocalization.string($0, locale: locale) }
    }

    /// 行首的动作；新增不写，纸条标题已经说了。
    private var action: String? {
        switch change.kind {
        case .created: nil
        case .updated: VoiceEntryChangeText.action(for: .updated, locale: locale)
        case .deleted: VoiceEntryChangeText.action(for: .deleted, locale: locale)
        case .account, .recurring, .subscription: change.accountAction
        }
    }

    /// 待确认字段的说明。
    private var inferred: String? {
        VoiceEntryChangeText.inferredText(change.inferredFields, locale: locale)
    }

    /// 新建建议分类的按钮文字，例如「新增分类「育儿」」；没有建议、分类已确认或不能就地新建时为 `nil`。
    private var suggestedCategoryTitle: String? {
        guard canCreateSuggestedCategory,
              change.kind == .created,
              change.inferredFields.contains(VoiceInferredField.category.rawValue),
              let name = change.suggestedCategoryName
        else { return nil }
        return String(format: AccountLocalization.string("voice.change.category.create", locale: locale), locale: locale, name)
    }
}

/// 一笔流水名称下面的小字：日期和账户，例如「9月28日 · 微信」；日期只在不是今天时写。
///
/// 点了踩之后今天也写出来：用户要能看见 AI 记成了哪天，才说得清日期对不对，红圈也才有地方圈。
private struct AIChatEntryDetail: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar

    /// `YYYYMMDD` 记账日。
    let transactionDay: Int

    /// 所属账户的名称；账户不存在时为 nil。
    let accountName: String?

    /// 这一轮的赞踩；不圈时为 nil。
    let mark: AIFeedbackMark?

    /// 要写的日期；不用写时为 nil。
    private var dateText: String? {
        if let date = VoiceEntryChangeText.date(transactionDay: transactionDay, locale: locale, calendar: calendar) {
            return date
        }
        return mark?.rating == .down ? AccountLocalization.string("voice.change.today", locale: locale) : nil
    }

    var body: some View {
        let dateText = dateText
        if dateText != nil || accountName != nil {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                if let dateText {
                    Text(dateText)
                        .lineLimit(1)
                        .fixedSize()
                        .aiFeedbackRing(mark, for: [.date])
                        .transition(.opacity)
                    if accountName != nil {
                        Text(verbatim: " · ")
                            .accessibilityHidden(true)
                            .transition(.opacity)
                    }
                }
                if let accountName {
                    Text(accountName)
                        .lineLimit(2)
                        .aiFeedbackRing(mark, for: [.account])
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

/// 纸条上一行的按钮外观：按下时铺一层浅底，底色比行稍宽，像在纸上按了一下；不能点时没有变化。
///
/// 底色用跟随外观的墨色透明度，浅色和深色纸面上都看得出来。
private struct AIChatChangeRowButtonStyle: ButtonStyle {
    /// 这一行能不能点；删除、撤销或目标已经不在时不铺底色。
    let isEnabled: Bool

    func makeBody(configuration: Configuration) -> some View {
        let isHighlighted = isEnabled && configuration.isPressed
        configuration.label
            .contentShape(Rectangle())
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(isHighlighted ? 0.07 : 0))
                    // 底色往外扩一点，盖住图标和箭头的边，不贴着文字
                    .padding(.horizontal, -8)
                    .padding(.vertical, -6)
            }
            .animation(.easeOut(duration: 0.12), value: isHighlighted)
    }
}

/// 红色虚线：标出还没确认的字段，提示可以点。
private struct AIChatDashedLine: View {
    var body: some View {
        GeometryReader { proxy in
            Path { path in
                path.move(to: CGPoint(x: 0, y: proxy.size.height / 2))
                path.addLine(to: CGPoint(x: proxy.size.width, y: proxy.size.height / 2))
            }
            .stroke(Color(.ledgerRed), style: StrokeStyle(lineWidth: 1.2, dash: [3, 2]))
        }
        .frame(height: 1.5)
        .accessibilityHidden(true)
    }
}

// MARK: - 查账结果

/// 查账的结果：大数字加分布图。图是单一系列：只高亮选中的一段并标出它的金额，点其他柱子切换。
private struct AIChatInsightCard: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 查询结果。
    let insight: AIChatInsight

    /// 是否播放入场动效。
    let animatesEntrance: Bool

    /// 选中的柱子；默认最新一段。
    @State private var selectedBucketID: Int?

    /// 柱子是否已经长出来。
    @State private var isGrown = false

    /// 柱子的最大高度。
    private static let chartHeight: CGFloat = 72

    /// 当前选中的一段。
    private var selectedBucket: AIChatInsight.Bucket? {
        insight.buckets.first { $0.id == selectedBucketID } ?? insight.buckets.last
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(insight.title)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(insight.formattedTotal)
                .font(.system(.largeTitle, design: .serif).weight(.medium).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let subtitle {
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if !insight.buckets.isEmpty {
                chart
                    .padding(.top, 10)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.paperSurface), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        }
        .onAppear {
            guard animatesEntrance, !reduceMotion else {
                isGrown = true
                return
            }
            withAnimation(.spring(duration: 0.7, bounce: 0.2).delay(0.15)) {
                isGrown = true
            }
        }
        .accessibilityIdentifier("voice-chat-insight")
    }

    /// 与上一期的差额和收入合计。
    private var subtitle: String? {
        var parts: [String] = []
        if let comparison = insight.comparison {
            parts.append(AccountLocalization.formatted(
                comparison.isLess ? "voice.chat.insight.less" : "voice.chat.insight.more",
                value: comparison.formattedDelta,
                locale: locale
            ))
        }
        if let income = insight.formattedIncome {
            parts.append(AccountLocalization.formatted("voice.chat.insight.income", value: income, locale: locale))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// 分布图：只标选中一段的金额，横轴文字放不下时隔一个显示。
    private var chart: some View {
        let maxValue = max(insight.buckets.map(\.value).max() ?? 0, 0.01)
        let labelStride = insight.buckets.count > 7 ? 2 : 1
        return VStack(alignment: .leading, spacing: 6) {
            if let selectedBucket {
                HStack(spacing: 6) {
                    Text(selectedBucket.label)
                        .foregroundStyle(.secondary)
                    Text(selectedBucket.formattedValue)
                        .font(.system(.footnote, design: .serif).weight(.medium).monospacedDigit())
                        .contentTransition(reduceMotion ? .identity : .numericText())
                }
                .font(.footnote)
                .accessibilityHidden(true)
            }
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(Array(insight.buckets.enumerated()), id: \.element.id) { index, bucket in
                    let isSelected = bucket.id == selectedBucket?.id
                    // 倒序数才能保证最新一段总有文字
                    let showsLabel = (insight.buckets.count - 1 - index) % labelStride == 0
                    Button {
                        AppHaptics.play(.selection)
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                            selectedBucketID = bucket.id
                        }
                    } label: {
                        VStack(spacing: 4) {
                            UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4, style: .continuous)
                                .fill(isSelected ? Color(.ledgerRed) : Color.primary.opacity(0.16))
                                .frame(height: isGrown ? barHeight(bucket.value, maxValue: maxValue) : 0)
                                .frame(height: Self.chartHeight, alignment: .bottom)
                            Text(showsLabel ? bucket.label : " ")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: "\(bucket.label) \(bucket.formattedValue)"))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
    }

    /// 柱子高度：没有金额时不画，有金额时至少看得见。
    private func barHeight(_ value: Double, maxValue: Double) -> CGFloat {
        guard value > 0 else { return 0 }
        return max(3, Self.chartHeight * CGFloat(value / maxValue))
    }
}
