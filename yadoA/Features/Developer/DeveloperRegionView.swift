#if DEBUG
import SwiftData
import SwiftUI

/// 「开发 › 地区和服务器」：模拟在别的国家或地区使用（见 `AppRegion`），并可把账本币种改成该地区的货币；
/// 显示线上连美国还是广州（见 `ServerRegion`），未登录时可以手动指定，用 DebugProd 包测大陆那套服务器。
struct DeveloperRegionView: View {
    @Environment(\.locale) private var locale
    @Environment(AuthStore.self) private var authStore
    @Environment(\.modelContext) private var modelContext

    /// 当前账本币种，地区测试里对照显示。
    @Environment(\.ledgerCurrencyCode) private var ledgerCurrencyCode

    /// 模拟地区（两位地区代码）；没存表示跟随手机。只在 dev 环境的开发包里生效，见 `AppRegion`。
    @AppStorage(AppRegion.overrideStorageKey) private var regionOverride: String?

    /// 存下的服务器地区（`ServerRegion.rawValue`）；没存表示美国。只用来让本页随地区变化刷新，取值走 `ServerRegion`。
    @AppStorage(ServerRegion.storageKey) private var storedServerRegion: String?

    /// 开发页手动指定的服务器地区（`ServerRegion.rawValue`）；没存表示登录时按 App Store 地区判断。
    @AppStorage(ServerRegion.debugOverrideStorageKey) private var serverRegionOverride: String?

    /// 最近一次「把账本币种改成该地区货币」的结果，显示在地区测试的脚注里。
    @State private var regionToolResult: String?

    var body: some View {
        Form {
            // 模拟地区只给连 dev 的包：DebugProd 连的是线上数据，改账本币种会同步到线上
            if AppEnvironment.current == .dev {
                regionToolsSection
            }

            serverRegionSection
        }
        .developerPage("developer.page.region")
    }

    /// 地区测试：把 App 当成在别的国家或地区使用（语言不变），看默认币种、金额写法、正负颜色等是否正常；
    /// 账本已有账户时币种不会跟着地区变，可以一键把账本币种改成该地区的货币。
    private var regionToolsSection: some View {
        let selectedCode = AppRegion.normalizedCode(regionOverride)
        let effectiveCode = selectedCode ?? Locale.current.region?.identifier
        let regionCurrency = effectiveCode.flatMap(AppRegion.currencyCode(forRegion:))
        return Section {
            Picker(
                text("developer.region.simulated"),
                selection: Binding(
                    get: { selectedCode },
                    set: { code in
                        regionOverride = code
                        regionToolResult = nil
                    }
                )
            ) {
                Text(text("developer.region.followDevice")).tag(String?.none)
                ForEach(AppRegion.simulatedRegionCodes, id: \.self) { code in
                    Text(regionTitle(code)).tag(String?.some(code))
                }
            }
            .accessibilityIdentifier("developer-region")

            DeveloperInfoRow(
                titleKey: "developer.region.effective",
                value: [effectiveCode, regionCurrency].compactMap(\.self).joined(separator: " · ")
            )
            DeveloperInfoRow(titleKey: "developer.region.ledgerCurrency", value: ledgerCurrencyCode)

            // 账本币种已经是该地区的货币，或者该货币不在可选币种里时不显示
            if let regionCurrency, regionCurrency != ledgerCurrencyCode, BookkeepingCurrency.isSelectable(regionCurrency) {
                Button(
                    AccountLocalization.formatted("developer.region.applyCurrency", value: regionCurrency, locale: locale)
                ) {
                    changeLedgerCurrency(to: regionCurrency)
                }
                .accessibilityIdentifier("developer-region-apply-currency")
            }
        } header: {
            Text(text("developer.section.region"))
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if let regionToolResult {
                    Text(regionToolResult)
                        .foregroundStyle(.primary)
                }
                Text(text("developer.region.footer"))
            }
        }
    }

    /// 服务器地区：显示线上连哪套服务器；未登录时可手动指定（覆盖 App Store 地区判断），已登录时只读。
    ///
    /// dev 包只有一套 dev 服务，这里选了也不改地址；要测大陆那套用 DebugProd 包。
    private var serverRegionSection: some View {
        let current = ServerRegion(rawValue: storedServerRegion ?? "") ?? .global
        let isSignedIn = authStore.isAuthenticated
        return Section {
            DeveloperInfoRow(
                titleKey: "developer.serverRegion.current",
                value: "\(text(current.localizationKey)) · \(URL(string: AuthConfig.endpoint)?.host() ?? "—")"
            )

            Picker(
                text("developer.serverRegion.override"),
                selection: Binding(
                    get: { serverRegionOverride.flatMap(ServerRegion.init(rawValue:)) },
                    set: { authStore.setServerRegionOverride($0) }
                )
            ) {
                Text(text("developer.serverRegion.followStorefront")).tag(ServerRegion?.none)
                ForEach(ServerRegion.allCases, id: \.self) { region in
                    Text(text(region.localizationKey)).tag(ServerRegion?.some(region))
                }
            }
            .disabled(isSignedIn)
            .accessibilityIdentifier("developer-server-region")
        } header: {
            Text(text("developer.section.serverRegion"))
        } footer: {
            Text(text(isSignedIn ? "developer.serverRegion.footer.signedIn" : "developer.serverRegion.footer"))
        }
    }

    /// 地区选项的标题：当前语言下的地区名加代码，例如「美国 (US)」。
    ///
    /// - Parameter code: 两位地区代码。
    private func regionTitle(_ code: String) -> String {
        "\(locale.localizedString(forRegionCode: code) ?? code) (\(code))"
    }

    /// 把整个账本换成某个币种（只换符号，金额不换算），和设置里改记账币种走同一个仓库方法。
    ///
    /// - Parameter code: 目标币种代码。
    private func changeLedgerCurrency(to code: String) {
        do {
            try LocalLedgerCurrencyRepository(container: modelContext.container).change(to: code)
            regionToolResult = text("developer.region.applyCurrency.done")
        } catch {
            regionToolResult = AccountLocalization.formatted(
                "developer.region.applyCurrency.failed",
                value: String(describing: error),
                locale: locale
            )
        }
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
#endif
