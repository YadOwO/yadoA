import Testing
@testable import yadoA

/// 订阅名的归一化：用例照抄 yado_ai 的 matching.test.ts，两边规则改了要一起改。
@Suite("订阅名归一化")
struct SubscriptionNameMatchingTests {
    @Test("服务本名：去掉末尾的套餐说法", arguments: [
        ("ChatGPT Plus", "chatgpt"),
        ("Claude Max", "claude"),
        ("YouTube Premium Family", "youtube"),
        ("爱奇艺黄金VIP", "爱奇艺"),
        ("网易云音乐黑胶VIP", "网易云音乐"),
        ("B站大会员", "b站"),
        ("Keep会员", "keep"),
    ])
    func coreNameDropsPlanSuffixes(name: String, expected: String) {
        #expect(SubscriptionNameMatching.coreName(name) == expected)
    }

    @Test("服务本名：去掉加号和括号内容", arguments: [
        ("Disney+", "disney"),
        ("iCloud+", "icloud"),
        ("Spotify（家庭）", "spotify"),
        ("百度网盘【年付】超级会员", "百度网盘"),
    ])
    func coreNameDropsPlusAndBrackets(name: String, expected: String) {
        #expect(SubscriptionNameMatching.coreName(name) == expected)
    }

    @Test("服务本名：英文后缀只按整词去掉，名字本身就是后缀时保留", arguments: [
        ("Netflixpro", "netflixpro"),
        ("Google One", "google one"),
        ("Apple TV+", "apple tv"),
        ("会员", "会员"),
        ("Pro", "pro"),
    ])
    func coreNameKeepsProductWords(name: String, expected: String) {
        #expect(SubscriptionNameMatching.coreName(name) == expected)
    }

    @Test("叫法的键：去掉空格和符号，全角转半角")
    func aliasKeySquashes() {
        #expect(SubscriptionNameMatching.aliasKey("Chat GPT Plus") == "chatgpt")
        #expect(SubscriptionNameMatching.aliasKey("ＣｈａｔＧＰＴ") == "chatgpt")
        #expect(SubscriptionNameMatching.aliasKey("Apple TV+") == "appletv")
        #expect(SubscriptionNameMatching.aliasKey("  ") == "")
    }

    @Test("拆出套餐说法：保留用户的原样，末尾的括号和符号也归到后半段")
    func splitPlanKeepsOriginalTail() {
        #expect(Self.joined(SubscriptionNameMatching.splitPlan("gpt Plus")) == "gpt| Plus")
        #expect(Self.joined(SubscriptionNameMatching.splitPlan("B站大会员")) == "B站|大会员")
        #expect(Self.joined(SubscriptionNameMatching.splitPlan("Spotify (家庭)")) == "Spotify| (家庭)")
        #expect(Self.joined(SubscriptionNameMatching.splitPlan("GPT+")) == "GPT|+")
        #expect(Self.joined(SubscriptionNameMatching.splitPlan("Netflix")) == "Netflix|")
        #expect(Self.joined(SubscriptionNameMatching.splitPlan("会员")) == "会员|")
    }

    /// 把拆出的两段用「|」连起来，方便比较。
    private static func joined(_ split: (core: String, tail: String)) -> String {
        "\(split.core)|\(split.tail)"
    }

    @Test("换成正式名称：英文接英文时补空格")
    func renamedJoinsTail() {
        #expect(SubscriptionNameMatching.renamed(officialName: "ChatGPT", tail: " Plus") == "ChatGPT Plus")
        #expect(SubscriptionNameMatching.renamed(officialName: "哔哩哔哩", tail: "大会员") == "哔哩哔哩大会员")
        #expect(SubscriptionNameMatching.renamed(officialName: "Netflix", tail: "VIP") == "Netflix VIP")
        #expect(SubscriptionNameMatching.renamed(officialName: "Netflix", tail: "") == "Netflix")
    }
}
