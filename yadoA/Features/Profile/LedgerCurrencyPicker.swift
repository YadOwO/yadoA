import SwiftUI

/// 币种选择页，「我的 › 记账设置 › 记账币种」、首次引导的建账户一步，以及记账时选外币共用。
///
/// 记账选外币时由调用方在最前面加几组（主货币、最近用过的外币），这几组里出现过的币种不再在后面重复。
/// 常用币种排在前面，其余 ISO 常用币种按名称排在「全部币种」里；搜索时只显示按代码、名称或符号匹配上的项，
/// 一项都没搜到时显示手绘放大镜的空状态。
/// 外观和默认账户选择页一致：纸面上衬线小标题加手绘方框卡片（`LedgerFormPage`、`LedgerCard`），不用系统分组列表。
/// 点一行只回传所选代码，由调用方决定要不要关闭页面、要不要确认；页面本身只负责左上角的关闭按钮。
struct LedgerCurrencyPicker: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    /// 当前选中的币种代码，该行打勾。
    let selection: String

    /// 导航标题的文案键。
    let titleKey: String

    /// 排在常用币种前面的几组，例如记账时的「主货币」「最近用过」；没有币种的组不显示。
    let leadingGroups: [CurrencyPickerGroup]

    /// 列表和每一行自动化标识的前缀。
    let identifierPrefix: String

    /// 用户点选了某个币种；选中当前币种也会回传。
    let onSelect: (String) -> Void

    /// 创建币种选择页。
    ///
    /// - Parameters:
    ///   - selection: 当前选中的币种代码。
    ///   - titleKey: 导航标题的文案键，默认「记账币种」。
    ///   - leadingGroups: 排在常用币种前面的几组。
    ///   - identifierPrefix: 自动化标识前缀，默认 `ledger-currency`。
    ///   - onSelect: 点选某个币种后的回调。
    init(
        selection: String,
        titleKey: String = "settings.currency.title",
        leadingGroups: [CurrencyPickerGroup] = [],
        identifierPrefix: String = "ledger-currency",
        onSelect: @escaping (String) -> Void
    ) {
        self.selection = selection
        self.titleKey = titleKey
        self.leadingGroups = leadingGroups
        self.identifierPrefix = identifierPrefix
        self.onSelect = onSelect
    }

    /// 搜索栏里的文字。
    @State private var query = ""

    /// 列表里的一行：币种代码、本地化名称和符号。
    private struct Entry: Identifiable {
        /// ISO 4217 货币代码。
        let code: String
        /// 当前语言下的币种名称。
        let name: String
        /// 当前语言下的币种符号。
        let symbol: String

        var id: String { code }

        /// 搜索词是否命中代码、名称或符号。
        func matches(_ query: String) -> Bool {
            code.localizedCaseInsensitiveContains(query)
                || name.localizedCaseInsensitiveContains(query)
                || symbol.localizedCaseInsensitiveContains(query)
        }
    }

    /// 一个分组：标题键和组内的币种。
    private struct EntryGroup: Identifiable {
        /// 分组标题的本地化键。
        let titleKey: String
        /// 组内的币种。
        let entries: [Entry]

        var id: String { titleKey }
    }

    var body: some View {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayedGroups = groups(matching: trimmedQuery)

        NavigationStack {
            // 骨架自带宽屏时约 620pt 居中、纸色底铺满
            LedgerFormPage {
                ForEach(displayedGroups) { group in
                    section(group)
                }
            }
            // 先声明为容器，列表的标识才不会盖掉每一行的标识
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("\(identifierPrefix)-list")
            // 滚动视图一直在，搜索栏不会因为结果清空而收起
            .overlay {
                if displayedGroups.isEmpty {
                    noResultsContent(trimmedQuery)
                }
            }
            .navigationTitle(text(titleKey))
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: text("settings.currency.search"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        // 标题加图标：iPhone Duo 外屏把工具栏竖排在侧边时只有带图标的按钮能竖排
                        Label(text("common.close"), systemImage: "xmark")
                    }
                    .accessibilityIdentifier("\(identifierPrefix)-close")
                }
            }
        }
    }

    /// 要显示的分组：没有搜索词时是「常用」和「全部币种」，有搜索词时只留命中的项，空分组不显示。
    private func groups(matching query: String) -> [EntryGroup] {
        let commonCodes = BookkeepingCurrency.commonCodes
        let codes = BookkeepingCurrency.selectableCodes()
        let symbols = BookkeepingCurrency.symbols(for: codes, locale: locale)
        let entries = codes.map {
            Entry(
                code: $0,
                name: BookkeepingCurrency.displayName(for: $0, locale: locale),
                symbol: symbols[$0] ?? $0
            )
        }
        // 调用方加的几组排最前，组里出现过的币种不在后面重复
        let leading = leadingGroups.map { group in
            EntryGroup(
                titleKey: group.titleKey,
                entries: group.codes.compactMap { code in entries.first { $0.code == code } }
            )
        }
        .filter { !$0.entries.isEmpty }
        let pinnedCodes = Set(leading.flatMap { $0.entries.map(\.code) })
        // 常用币种保持 `commonCodes` 的顺序，其余按名称排序
        let common = commonCodes.filter { !pinnedCodes.contains($0) }
            .compactMap { code in entries.first { $0.code == code } }
        let others = entries.filter { !commonCodes.contains($0.code) && !pinnedCodes.contains($0.code) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let allGroups = leading + [
            EntryGroup(titleKey: "settings.currency.section.common", entries: common),
            EntryGroup(titleKey: "settings.currency.section.all", entries: others)
        ]
        guard !query.isEmpty else { return allGroups.filter { !$0.entries.isEmpty } }
        return allGroups
            .map { EntryGroup(titleKey: $0.titleKey, entries: $0.entries.filter { $0.matches(query) }) }
            .filter { !$0.entries.isEmpty }
    }

    /// 一个分组：衬线小标题加一张手绘方框卡片，和默认账户选择页的分组写法一致。
    private func section(_ group: EntryGroup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text(group.titleKey))
                .font(.system(.subheadline, design: .serif, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .accessibilityAddTraits(.isHeader)

            LedgerCard(seed: group.titleKey.handDrawnSeed) {
                ForEach(group.entries) { entry in
                    row(entry)
                }
            }
        }
    }

    /// 一行：名称、代码、符号，当前选中的打勾；勾不论选没选都占位，符号才能上下对齐。
    private func row(_ entry: Entry) -> some View {
        let isSelected = entry.code == selection
        return Button {
            onSelect(entry.code)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name)
                        .foregroundStyle(.primary)
                    Text(entry.code)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text(entry.symbol)
                    .foregroundStyle(.secondary)
                Image(systemName: "checkmark")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tint)
                    .opacity(isSelected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .ledgerCardRow()
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("\(identifierPrefix)-row-\(entry.code)")
    }

    /// 搜索没有命中任何币种：沿用系统空状态的排版，图标换成手绘放大镜，和记账搜索页一致。
    ///
    /// - Parameter query: 去掉首尾空白后的搜索词。
    private func noResultsContent(_ query: String) -> some View {
        ContentUnavailableView {
            Label {
                Text(text("settings.currency.search.empty.title"))
            } icon: {
                HandDrawnMagnifierIllustration()
            }
        } description: {
            Text(String(format: text("settings.currency.search.empty.message"), locale: locale, query))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(identifierPrefix)-empty")
    }

    /// 按应用当前语言解析 String Catalog 文案。
    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

/// 币种选择页最前面由调用方指定的一组币种。
struct CurrencyPickerGroup: Equatable {
    /// 分组标题的本地化键。
    let titleKey: String

    /// 组内的币种代码，按给定顺序显示；不在可选币种里的代码忽略。
    let codes: [String]
}
