import SwiftUI

/// 编辑银行卡、信用卡时更换所属机构：先列本地的机构，末尾可以去别的国家或地区挑。
///
/// 列表和新建账户时是同一份，只列同一账户类型的机构。点一下就选好，由调用方收起整个选择流程；
/// 选中只改编辑页的草稿，保存后才生效。
struct AccountInstitutionPickerView: View {
    @Environment(\.locale) private var locale

    /// 账户类型，只列这一类的机构。
    let accountType: AccountType

    /// 当前选中的机构模板；行尾打勾。
    let selectedTemplateID: String?

    /// 选中一家机构后的回调。
    let onSelect: (AccountTemplate) -> Void

    /// 手机所在地区（开发包可模拟）；打开页面时取一次。
    @State private var region = AppRegion.code

    var body: some View {
        LedgerFormPage {
            AccountInstitutionCard(
                templates: accountType.templates(region: region),
                selectedTemplateID: selectedTemplateID,
                seed: 134,
                onSelect: onSelect
            )

            let otherRegions = AccountTemplate.otherRegionCodes(excluding: region, accountType: accountType)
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

    /// 别的国家和地区，点了看当地的机构。
    private func regionList(_ codes: [String]) -> some View {
        LedgerFormPage {
            LedgerCard(seed: 136) {
                ForEach(codes, id: \.self) { code in
                    NavigationLink {
                        LedgerFormPage {
                            AccountInstitutionCard(
                                templates: AccountTemplate.regionalTemplates(for: accountType, region: code),
                                selectedTemplateID: selectedTemplateID,
                                seed: 137,
                                onSelect: onSelect
                            )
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
