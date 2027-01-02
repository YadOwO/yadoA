import SwiftUI

/// 编辑银行卡、信用卡时更换所属机构：先列本地的机构，末尾可以去别的国家或地区挑。
///
/// 列表和新建账户时是同一份，只列同一账户类型的机构；信用卡和信用支付存的是同一种类型，两组都列、可以互换
/// （例如以前把抖音月付建成了「其他信用卡」）。点一下就选好，由调用方收起整个选择流程；
/// 选中只改编辑页的草稿，保存后才生效。
struct AccountInstitutionPickerView: View {
    @Environment(\.locale) private var locale

    /// 账户类型，只列这种类型的机构。
    let accountType: AccountType

    /// 当前选中的机构模板；行尾打勾。
    let selectedTemplateID: String?

    /// 选中一家机构后的回调。
    let onSelect: (AccountTemplate) -> Void

    /// 手机所在地区（开发包可模拟）；打开页面时取一次。
    @State private var region = AppRegion.code

    /// 要列的分类，账户现在所在的那一组在前。
    private var categories: [AccountCategory] {
        let current = AccountCategory(accountType: accountType, templateID: selectedTemplateID)
        let all = AccountCategory.categories(of: accountType)
        return all.filter { $0 == current } + all.filter { $0 != current }
    }

    var body: some View {
        LedgerFormPage {
            institutionGroups { $0.templates(region: region) }

            let otherRegions = AccountTemplate.otherRegionCodes(excluding: region, categories: categories)
            if !otherRegions.isEmpty {
                LedgerCard(seed: 135) {
                    NavigationLink {
                        regionList(otherRegions)
                    } label: {
                        HStack(spacing: 12) {
                            Text(AccountLocalization.string("account.creation.other_regions", locale: locale))
                            Spacer(minLength: 8)
                            LedgerChevron()
                        }
                        .ledgerCardRow()
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("account-institution-other-regions")
                }
            }
        }
        .navigationTitle(AccountLocalization.string("account.detail.institution", locale: locale))
        .navigationBarTitleDisplayMode(.inline)
    }

    /// 每个分类一张卡片；不止一组时各带小标题，没有机构的分类不出现。
    ///
    /// - Parameter templates: 取某个分类要列的机构。
    @ViewBuilder
    private func institutionGroups(templates: @escaping (AccountCategory) -> [AccountTemplate]) -> some View {
        let listed = categories.filter { !templates($0).isEmpty }
        ForEach(listed) { category in
            VStack(alignment: .leading, spacing: 8) {
                if listed.count > 1 {
                    Text(category.title(locale: locale))
                        .font(.system(.subheadline, design: .serif, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .accessibilityAddTraits(.isHeader)
                }
                AccountInstitutionCard(
                    templates: templates(category),
                    selectedTemplateID: selectedTemplateID,
                    seed: category.rawValue.handDrawnSeed,
                    onSelect: onSelect
                )
            }
        }
    }

    /// 别的国家和地区，点了看当地的机构。
    private func regionList(_ codes: [String]) -> some View {
        LedgerFormPage {
            LedgerCard(seed: 136) {
                ForEach(codes, id: \.self) { code in
                    NavigationLink {
                        LedgerFormPage {
                            institutionGroups { $0.regionalTemplates(region: code) }
                        }
                        .navigationTitle(AccountTemplate.regionName(code, locale: locale))
                        .navigationBarTitleDisplayMode(.inline)
                    } label: {
                        HStack(spacing: 12) {
                            Text(AccountTemplate.regionName(code, locale: locale))
                            Spacer(minLength: 8)
                            LedgerChevron()
                        }
                        .ledgerCardRow()
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("account-institution-region-\(code)")
                }
            }
        }
        .navigationTitle(AccountLocalization.string("account.creation.other_regions.title", locale: locale))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 一张列出机构的卡片，当前选中的在行尾打勾。
private struct AccountInstitutionCard: View {
    @Environment(\.locale) private var locale

    /// 要列出的机构。
    let templates: [AccountTemplate]

    /// 当前选中的机构模板。
    let selectedTemplateID: String?

    /// 方框的笔迹种子。
    let seed: UInt64

    /// 选中一家机构后的回调。
    let onSelect: (AccountTemplate) -> Void

    var body: some View {
        LedgerCard(seed: seed) {
            ForEach(templates) { template in
                let isSelected = template.id == selectedTemplateID
                Button {
                    onSelect(template)
                } label: {
                    HStack(spacing: 12) {
                        AccountTemplateIcon(template: template)
                        Text(template.name(locale: locale))
                        Spacer(minLength: 8)
                        if isSelected {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.tint)
                                .accessibilityHidden(true)
                        }
                    }
                    .ledgerCardRow()
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("account-institution-\(template.id)")
            }
        }
    }
}
