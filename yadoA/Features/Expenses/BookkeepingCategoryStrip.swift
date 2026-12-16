import SwiftUI

/// 半屏小票顶部横排的一行分类：点一下就换，末尾的「更多」打开完整分类面板。
///
/// 样式与完整分类面板一致：图标落在随手涂出的色块上，选中的那个涂成实墨色。
/// 分类多时横向滑动，打开时和换了分类后都把选中的那个滚到可见处。
struct BookkeepingCategoryStrip: View {
    @Environment(\.locale) private var locale

    /// 当前收支方向下的分类，已按用户排序。
    let categories: [BookkeepingCategoryItem]

    /// 当前选中的分类 key；当前方向还没有可用分类时为 `nil`。
    let selectedKey: String?

    /// 自动化标识的稳定前缀。
    let identifierPrefix: String

    /// 点了一个分类。
    let onSelect: (BookkeepingCategoryItem) -> Void

    /// 点了「更多」，打开完整分类面板。
    let onMore: () -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 6) {
                    ForEach(categories) { category in
                        categoryButton(category)
                            .id(category.key)
                    }
                    moreButton
                }
                .padding(.horizontal, 2)
                .padding(.vertical, 4)
            }
            .scrollIndicators(.hidden)
            .onAppear {
                scrollToSelection(proxy, animated: false)
            }
            .onChange(of: selectedKey) { _, _ in
                scrollToSelection(proxy, animated: true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(identifierPrefix)-category-strip")
    }

    /// 单个分类按钮。
    private func categoryButton(_ category: BookkeepingCategoryItem) -> some View {
        let isSelected = category.key == selectedKey
        return Button {
            onSelect(category)
        } label: {
            label(
                symbolName: category.symbolName,
                title: category.title(locale: locale),
                seed: category.key.handDrawnSeed,
                isSelected: isSelected
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("\(identifierPrefix)-category-\(category.key)")
    }

    /// 末尾的「更多」：在完整面板里能切换收支方向、管理分类。
    private var moreButton: some View {
        Button(action: onMore) {
            label(
                symbolName: "square.grid.2x2",
                title: AccountLocalization.string("quick_edit.category.more", locale: locale),
                seed: "quick-edit-category-more".handDrawnSeed,
                isSelected: false
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("\(identifierPrefix)-category-more")
    }

    /// 分类按钮与「更多」共用的图标加名称样式。
    private func label(symbolName: String, title: String, seed: UInt64, isSelected: Bool) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbolName)
                .font(.body.weight(.medium))
                .foregroundStyle(isSelected ? Color(.onAccent) : Color.primary)
                .frame(width: 44, height: 44)
                .background {
                    HandDrawnBlob(seed: seed)
                        .fill(isSelected ? Color.accentColor : Color.primary.opacity(0.08))
                }
            Text(title)
                .font(.caption)
                .fontWeight(isSelected ? .semibold : .regular)
                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                .lineLimit(1)
        }
        .frame(width: 58)
        .contentShape(Rectangle())
    }

    /// 把选中的分类滚到中间；没有选中时不动。
    private func scrollToSelection(_ proxy: ScrollViewProxy, animated: Bool) {
        guard let selectedKey else { return }
        withAnimation(animated ? .easeInOut(duration: 0.25) : nil) {
            proxy.scrollTo(selectedKey, anchor: .center)
        }
    }
}
