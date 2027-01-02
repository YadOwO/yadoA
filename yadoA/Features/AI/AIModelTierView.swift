import SwiftUI

/// 某个入口的模型选择页：每个可选的模型档位一张卡片，介绍特点、每句点数和按余额还能说几句，点选后保存在本机。
///
/// 快捷语音和 AI 对话各选各的（`AIModelScope`）：“我的 › AI 点数 › 快捷语音模型”打开快捷语音的，聊天页打开 AI 对话的；
/// 页顶说明这个模型用在哪里、另一边在哪里选。
/// 卡片显示名称、每句扣的点数、按当前余额还能说几句、一句话特点和几条具体说明，没选过时用的档位（精准）带“默认”标记；
/// 选中的卡片用浅底色和加粗边框标出。客户端不认识或服务端未配置好的档位不显示。
/// 以后接入新档位时只需在 `AIModelTier` 补上文案，本页自动列出。DeepSeek 用自己的墨海卡片（`DeepSeekTierCard`）；
/// 它是会员专属的，选中前要不要先开会员、先同意，由 `aiModelTierChooser(scope:picked:)` 处理。
/// 前 3 次打开时，整页先是一片墨海，鲸鱼跃出水面，海再收进 DeepSeek 卡片（`DeepSeekEntrance`）。
/// 档位列表、余额与所选档位来自根部注入的 `AIPointsStore`，下拉刷新时重新查询。
/// 语音记账因点数不够所用档位而失败时，会话卡片和聊天页也会以弹层打开各自入口的这一页。
struct AIModelTierView: View {
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 当前账号的 AI 点数；预览中没有注入时为 nil。
    @Environment(AIPointsStore.self) private var points: AIPointsStore?

    /// 为哪个入口选模型。
    let scope: AIModelScope

    /// 「开发」页指定放哪一版入场动画；平时不传，按次数决定。
    var rehearsal: DeepSeekEntrance.Rehearsal?

    /// 用户刚点的档位，交给 `aiModelTierChooser(scope:picked:)` 处理。
    @State private var pickedTier: AIModelTier?

    /// 鲸鱼的入场动画。
    @State private var entrance = DeepSeekEntrance()

    /// 打开页面后有没有查完过一次；没查完之前显示加载中，不先闪一下取不到。
    @State private var hasFinishedLoading = false

    /// 页面内容的位置，入场动画里水下的那一份要和它对齐。
    @State private var contentFrame: CGRect = .zero

    var body: some View {
        ScrollView {
            content()
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .named(DeepSeekEntrance.pageSpace))
                } action: { frame in
                    contentFrame = frame
                    entrance.contentMoved(to: frame.minY)
                }
        }
        // 宽屏（iPad、iPhone Duo 两栏的右栏）居中排成阅读宽度，不铺满整栏
        .readableContentWidth()
        .paperPage()
        .overlay {
            if entrance.isRunning {
                DeepSeekEntranceOverlay(entrance: entrance, contentFrame: contentFrame) {
                    content(isSubmergedCopy: true)
                }
            }
        }
        .coordinateSpace(.named(DeepSeekEntrance.pageSpace))
        // 入场动画不挡操作：点一下就快进到底，点到的卡片照样选上
        .simultaneousGesture(
            TapGesture().onEnded { entrance.hurry() },
            including: entrance.isRunning ? .all : .subviews
        )
        .onAppear { beginEntrance() }
        .onDisappear { entrance.finish() }
        .navigationTitle(text(scope.titleKey))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // 标题还淹在墨海里时换成纸色，水退过去就还给系统
            if entrance.isTitleUnderwater {
                ToolbarItem(placement: .principal) {
                    Text(text(scope.titleKey))
                        .font(.headline)
                        .foregroundStyle(Color(.onInkSea))
                        .accessibilityAddTraits(.isHeader)
                }
            }
        }
        .refreshable { await points?.refresh() }
        .task {
            // 之前没取到过模型列表时再取一次；取到过的直接显示
            if points?.tierList == nil {
                await points?.refresh()
            }
            hasFinishedLoading = true
        }
        .aiModelTierChooser(scope: scope, picked: $pickedTier)
        // 只跟用户的选择震动；刷新后默认档位变化引起的勾选变化不震
        .appHaptic(.selection, trigger: points?.selectedTier(for: scope))
    }

    /// 页面出现时决定放不放完整的入场动画。
    private func beginEntrance() {
        let hasDeepSeek = points?.tierList?.selectableTiers.contains(.deepseek) == true
        entrance.begin(
            canPlayFull: hasDeepSeek && !reduceMotion,
            isUsingDeepSeek: points?.displayTier(for: scope) == .deepseek,
            rehearsal: rehearsal
        )
    }

    // MARK: - 页面内容

    /// 说明、各档位的卡片和页尾。
    ///
    /// - Parameter isSubmergedCopy: 是否为入场动画里泡在水下的那一份；那一份不接触摸。
    private func content(isSubmergedCopy: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(text(scope.scopeNoteKey))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 20)
                .accessibilityIdentifier("ai-tier-scope-note")

            if let points, let tierList = points.tierList {
                if tierList.selectableTiers.isEmpty {
                    ProfileSettingsSection(nil, seed: "ai.tier.empty") {
                        Text(text("ai.tier.empty"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                    }
                    .accessibilityIdentifier("ai-tier-empty")
                } else {
                    ForEach(tierList.selectableTiers) { tier in
                        let turnsLeft = points.turnsLeft(for: tier)
                        let isSelected = tier == points.displayTier(for: scope)
                        if tier == .deepseek {
                            DeepSeekTierCard(
                                tierList: tierList,
                                turnsLeft: turnsLeft,
                                isSelected: isSelected,
                                entrance: entrance,
                                isSubmergedCopy: isSubmergedCopy
                            ) {
                                pickedTier = tier
                            }
                        } else {
                            tierCard(tier, in: tierList, turnsLeft: turnsLeft, isSelected: isSelected)
                        }
                    }
                }
            } else if let points, hasFinishedLoading, !points.isRefreshing {
                ProfileSettingsSection(nil, seed: "ai.tier.empty") {
                    AILoadFailureRow(
                        messageKey: "ai.load.unavailable",
                        failure: points.tierListFailure,
                        isLoading: points.isRefreshing,
                        retryIdentifier: "ai-tier-retry"
                    ) {
                        await points.refresh()
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
            }

            Text(text("ai.tier.footnote"))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 20)
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 32)
    }

    // MARK: - 卡片

    /// 一个档位的卡片：图标、名称与默认标记、点数信息、一句话特点和具体特点，选中的打勾并加强调底色，整张可点。
    ///
    /// - Parameters:
    ///   - tier: 档位。
    ///   - tierList: 服务端的档位列表，用来取每句点数和默认档位。
    ///   - turnsLeft: 按当前余额还能说几句；还没取到余额时为 nil，不显示。
    ///   - isSelected: 是否为当前使用的档位。
    private func tierCard(
        _ tier: AIModelTier,
        in tierList: AIModelTierList,
        turnsLeft: Int?,
        isSelected: Bool
    ) -> some View {
        let pointsPerTurn = tierList.pointsPerTurn(for: tier.rawValue)
        return Button {
            pickedTier = tier
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Image(systemName: tier.symbol)
                    .font(.system(size: 21, weight: .regular))
                    .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                    .frame(width: 28)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(text(tier.titleKey))
                                .font(.system(.title3, design: .serif, weight: .semibold))
                            if tier == tierList.appDefaultTier {
                                defaultBadge
                            }
                        }
                        if let pointsPerTurn {
                            Text(pointsLine(pointsPerTurn: pointsPerTurn, turnsLeft: turnsLeft))
                                .font(.footnote)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Text(text(tier.summaryKey))
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(tier.highlights) { highlight in
                            highlightRow(highlight)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // 不选中时也占位，切换时文字不跳动
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.tint)
                    .opacity(isSelected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 20)
            .ledgerChoiceBorder(seed: "ai.tier.\(tier.rawValue)".handDrawnSeed, isSelected: isSelected)
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.2), value: isSelected)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("ai-tier-\(tier.rawValue)")
    }

    /// 点数信息，例如“每句 2 点 · 余额可说 49 句”；余额不够说一句时后半句用账本红提醒，还没取到余额时只显示每句点数。
    ///
    /// 拼成一段富文本而不是并排几个 `Text`，大字号下可以整体换行。
    ///
    /// - Parameters:
    ///   - pointsPerTurn: 该档位每句扣的点数。
    ///   - turnsLeft: 按当前余额还能说几句；为 nil 时不显示后半句。
    private func pointsLine(pointsPerTurn: Int, turnsLeft: Int?) -> AttributedString {
        var line = AttributedString(
            AccountLocalization.formatted(
                "ai.tier.perTurn",
                value: pointsPerTurn.formatted(.number.locale(locale)),
                locale: locale
            )
        )
        guard let turnsLeft else { return line }

        line += AttributedString(" · ")
        if turnsLeft > 0 {
            line += AttributedString(
                AccountLocalization.formatted(
                    "ai.tier.turnsLeft",
                    value: turnsLeft.formatted(.number.locale(locale)),
                    locale: locale
                )
            )
        } else {
            var warning = AttributedString(text("ai.tier.turnsLeft.none"))
            warning.swiftUI.foregroundColor = Color(.ledgerRed)
            line += warning
        }
        return line
    }

    /// 默认档位名称后的小标签：用户没选过档位时用的就是它。
    private var defaultBadge: some View {
        Text(text("ai.tier.default"))
            .font(.caption2.weight(.medium))
            .foregroundStyle(.tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.accentColor.opacity(0.14), in: Capsule())
    }

    /// 一条特点：小图标与说明首行对齐，说明可换行。
    ///
    /// - Parameter highlight: 特点。
    private func highlightRow(_ highlight: AIModelTierHighlight) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: highlight.symbol)
                .frame(width: 16)
                .accessibilityHidden(true)
            Text(text(highlight.textKey))
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

#Preview {
    NavigationStack { AIModelTierView(scope: .quickVoice) }
}
