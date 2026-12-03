import SwiftUI

/// 分类图标选择页：按主题分组浏览，顶部搜索栏按中英文关键词实时过滤。
struct CategorySymbolPickerView: View {
    @Environment(\.locale) private var locale

    /// 选中的图标，点选后写回，再通知打开它的页面关闭。
    @Binding var selection: String?

    /// 选中图标后由打开它的页面负责关闭本页。
    let onPicked: () -> Void

    /// 搜索栏当前输入的关键词。
    @State private var query = ""

    /// 根据可用宽度自动调整列数。
    private let columns = [
        GridItem(.adaptive(minimum: 56, maximum: 72), spacing: 12)
    ]

    var body: some View {
        let sections = CategorySymbolLibrary.search(query, locale: locale)

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                ForEach(sections) { section in
                    VStack(alignment: .leading, spacing: 12) {
                        Text(section.group.localizedTitle(locale: locale))
                            .font(.system(.headline, design: .serif))
                            .accessibilityAddTraits(.isHeader)

                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(section.symbols) { symbol in
                                CategorySymbolButton(symbol: symbol, isSelected: symbol.name == selection) {
                                    selection = symbol.name
                                    onPicked()
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
        .overlay {
            if sections.isEmpty {
                // 沿用系统搜索空状态的排版，图标换成和记账搜索页一样的手绘放大镜
                ContentUnavailableView {
                    Label {
                        Text(AccountLocalization.string("category.symbol.search.empty.title", locale: locale))
                    } icon: {
                        HandDrawnMagnifierIllustration()
                    }
                } description: {
                    Text(String(
                        format: AccountLocalization.string("category.symbol.search.empty.message", locale: locale),
                        locale: locale,
                        query.trimmingCharacters(in: .whitespacesAndNewlines)
                    ))
                }
            }
        }
        .searchable(
            text: $query,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: Text(AccountLocalization.string("category.symbol.search.prompt", locale: locale))
        )
        .paperPage()
        .navigationTitle(AccountLocalization.string("category.symbol.title", locale: locale))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 单个图标；当前选中的涂成实墨色。
///
/// 点选时必须先收起搜索再通知上层：搜索处于激活状态时直接弹出页面，上一页的导航栏按钮可能会消失。
/// `dismissSearch` 只有在 `.searchable` 修饰的内容内部才读得到，所以单独拆成子视图。
private struct CategorySymbolButton: View {
    /// 收起当前的搜索交互。
    @Environment(\.dismissSearch) private var dismissSearch

    /// 按钮展示的图标。
    let symbol: CategorySymbol

    /// 是否是当前选中的图标。
    let isSelected: Bool

    /// 收起搜索之后执行的选中动作。
    let onSelect: () -> Void

    var body: some View {
        Button {
            // 顺序不能反：要在写回选中值、弹出页面之前收起搜索
            dismissSearch()
            onSelect()
        } label: {
            Image(systemName: symbol.name)
                .font(.title2.weight(.medium))
                .foregroundStyle(isSelected ? Color(.onAccent) : Color.primary)
                .frame(width: 56, height: 56)
                .background {
                    HandDrawnBlob(seed: symbol.name.handDrawnSeed)
                        .fill(isSelected ? Color.accentColor : Color.primary.opacity(0.08))
                }
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(symbol.keywords.first ?? symbol.name))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("category-symbol-\(symbol.name)")
    }
}
