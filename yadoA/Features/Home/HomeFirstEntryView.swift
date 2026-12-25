import SwiftUI

/// 账本还空着时首页问的那一句：按现在几点问早饭、午饭还是晚饭，夜里问今天花了什么，再配一句照着说就能记上的例子。
///
/// 例子里不提付款方式：刚装好的 App 还没有账户，说了「微信付的」也对不上。
nonisolated enum HomeFirstEntryPrompt: String, CaseIterable, Sendable {
    /// 5 点到 10 点前。
    case morning
    /// 10 点到 16 点前。
    case noon
    /// 16 点到 22 点前。
    case evening
    /// 22 点到第二天 5 点前。
    case night

    /// 按几点选问哪一句。
    ///
    /// - Parameter hour: 当地时间的小时，0...23。
    init(hour: Int) {
        switch hour {
        case 5..<10: self = .morning
        case 10..<16: self = .noon
        case 16..<22: self = .evening
        default: self = .night
        }
    }

    /// 问话的文案键，例如「午饭花了多少？」。
    var questionKey: String { "home.first.question.\(rawValue)" }

    /// 例子的文案键，例如「午饭 28」。
    var exampleKey: String { "home.first.example.\(rawValue)" }
}

/// 整个账本还没有一笔收支时的首页：手绘小票、一句大字问话、照着说的例子，最下面一行小字说也能自己记。
///
/// 只在能用语音时显示；离线模式和某个月没有收支时仍是原来的空状态（见 `HomeEmptyState`）。记下第一笔就不再出现。
struct HomeFirstEntryView: View {
    @Environment(\.locale) private var locale
    @Environment(\.calendar) private var calendar
    @Environment(\.scenePhase) private var scenePhase

    /// 按几点打开的选问话；回到前台时重新看一次。
    @State private var now = Date.now

    /// 现在问哪一句。
    private var prompt: HomeFirstEntryPrompt {
        HomeFirstEntryPrompt(hour: calendar.component(.hour, from: now))
    }

    var body: some View {
        VStack(spacing: 0) {
            HandDrawnSlipIllustration()

            Text(text(prompt.questionKey))
                .font(.system(.title, design: .serif, weight: .medium))
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("home-first-question")
                .padding(.top, 20)

            Text(guide)
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.top, 12)

            Text(text("home.first.manual"))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.top, 26)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { now = .now }
        }
    }

    /// 「按住下面的麦克风，说「午饭 28」」；要说的那句用主文字色，一眼看到照着念什么。
    private var guide: AttributedString {
        let example = text(prompt.exampleKey)
        var guide = AttributedString(AccountLocalization.formatted("home.first.guide", value: example, locale: locale))
        if let range = guide.range(of: example) {
            guide[range].swiftUI.foregroundColor = Color.primary
            guide[range].swiftUI.font = Font.callout.weight(.medium)
        }
        return guide
    }

    private func text(_ key: String) -> String {
        AccountLocalization.string(key, locale: locale)
    }
}

#Preview {
    HomeFirstEntryView()
}
