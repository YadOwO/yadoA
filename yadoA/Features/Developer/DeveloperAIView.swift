#if DEBUG
import SwiftData
import SwiftUI

/// 「开发 › AI 和习惯」：AI 服务地址、DeepSeek 入场动画、「记住的习惯」示例和截图记账的免费次数。
///
/// 「DeepSeek 入场动画」可以随时重播模型选择页的完整版和短版，或把次数清零、照用户的样子从第 1 次看起（见 `DeepSeekEntrance`）。
struct DeveloperAIView: View {
    @Environment(\.locale) private var locale
    @Environment(\.modelContext) private var modelContext

    /// 当前账本币种，挑示例习惯用的账户。
    @Environment(\.ledgerCurrencyCode) private var ledgerCurrencyCode

    /// DeepSeek 完整版入场动画放过几次，见 `DeepSeekEntrance`。
    @AppStorage(DeepSeekEntrance.storageKey) private var entranceCount = 0

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    AIServiceSettingsView()
                } label: {
                    LabeledContent(
                        text("debug.aiService.title"),
                        value: AuthConfig.aiServiceURL.host() ?? "—"
                    )
                }
                .accessibilityIdentifier("developer-ai-service")

                // 截图记账的免费次数存在钥匙串里，卸载重装也不清，只能从这里重置
                Button(text("developer.app.resetScreenshotTrial")) {
                    ScreenshotFreeTrial.shared.resetForTesting()
                }
                .accessibilityIdentifier("developer-reset-screenshot-trial")
            }

            deepSeekEntranceSection

            habitToolsSection
        }
        .developerPage("developer.page.ai")
    }

    /// DeepSeek 入场动画：打开模型选择页重播，不占次数；次数清零后，从正常入口进去又能看 3 次完整版。
    private var deepSeekEntranceSection: some View {
        Section {
            NavigationLink(text("developer.entrance.full")) {
                AIModelTierView(scope: .chat, rehearsal: .full)
            }
            .accessibilityIdentifier("developer-entrance-full")

            NavigationLink(text("developer.entrance.brief")) {
                AIModelTierView(scope: .chat, rehearsal: .brief)
            }
            .accessibilityIdentifier("developer-entrance-brief")

            DeveloperInfoRow(titleKey: "developer.entrance.count", value: "\(entranceCount) / \(DeepSeekEntrance.fullShowLimit)")

            Button(text("developer.entrance.reset")) {
                entranceCount = 0
            }
            .disabled(entranceCount == 0)
            .accessibilityIdentifier("developer-entrance-reset")
        } header: {
            Text(text("developer.section.entrance"))
        } footer: {
            Text(text("developer.entrance.footer"))
        }
    }

    /// 「记住的习惯」测试：填几条示例看页面，看完清掉。
    private var habitToolsSection: some View {
        Section {
            Button(text("developer.habit.fill")) {
                BookkeepingHabitSamples.fill(.shared, accountIDs: habitSampleAccountIDs())
                AppToastCenter.shared.show(.success(text("developer.habit.filled")))
            }
            .disabled(!BookkeepingHabitStore.shared.isEnabled)
            .accessibilityIdentifier("developer-habit-fill")

            NavigationLink(text("habit.title")) {
                BookkeepingHabitsView()
            }
            .accessibilityIdentifier("developer-habit-open")

            Button(text("developer.habit.clear")) {
                BookkeepingHabitSamples.clear(.shared)
                AppToastCenter.shared.show(.success(text("developer.habit.cleared")))
            }
            .accessibilityIdentifier("developer-habit-clear")
        } header: {
            Text(text("developer.section.habit"))
        } footer: {
            Text(text("developer.habit.footer"))
        }
    }

    /// 示例习惯用的账户：能记账的，不含「不关联账户」。
    private func habitSampleAccountIDs() -> [UUID] {
        let accounts = (try? modelContext.fetch(FetchDescriptor<Account>())) ?? []
        return accounts
            .filter { !$0.isUnlinked && $0.acceptsBookkeepingEntries(ledgerCurrencyCode: ledgerCurrencyCode) }
            .map(\.id)
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}
#endif
