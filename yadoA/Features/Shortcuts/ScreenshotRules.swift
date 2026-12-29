import Foundation

/// 本机识别付款截图用的词和数，按识别的步骤分组。
///
/// 判断的步骤写在代码里，步骤里用到的词和数都在这里：App 自带一份（`builtIn`），服务端发布了更新的就用服务端的
/// （`ScreenshotRulesStore`），加一个店名、一种页面写法不用等 App 发版。
/// 服务端发布前会把存着的付款截图全部重新认一遍，有一张不对就发不出来；「金额认两遍」「要有两位小数」这类防记错的检查不放进来，改不掉。
///
/// 已经发布的字段不能改名、改意思，只能新增：旧版 App 也会收到同一份。
nonisolated struct ScreenshotRules: Codable, Equatable, Sendable {
    /// 是不是付款页，本机处理得了吗。
    var page: PageWords

    /// 哪个数是这笔的金额。
    var amount: AmountSize

    /// 钱是出去还是进来。
    var direction: DirectionWords

    /// 各栏叫什么名字。
    var labels: LabelNames

    /// 哪段字是商家。
    var merchant: MerchantNames

    /// 是微信还是支付宝的页面。
    var wallet: WalletColors

    /// 付款方式对应哪种账户。
    var account: AccountNames

    /// 花在哪一类。
    var category: CategoryWords

    /// 一组字样，出现其中一个就算对上。
    nonisolated struct Group: Codable, Equatable, Sendable {
        /// 对上之后是什么：分类 key、账户模板或银行代码。
        var key: String
        var keywords: [String]
    }

    nonisolated struct PageWords: Codable, Equatable, Sendable {
        /// 付款页上一定会有的字样，一个都没有的截图不当付款页。
        var paid: [String]
        /// 没付成的字样，有就不记。
        var failed: [String]
        /// 规则处理不了的字样，有就整张交给 AI。
        var unsupported: [String]
        /// 整行以这些字结尾的，是在自己的账户之间转钱，不是收支。
        var ownTransferEndings: [String]
    }

    nonisolated struct AmountSize: Codable, Equatable, Sendable {
        /// 金额的字至少要比页面上字的中位数大多少倍，才算这一页的主金额。
        var minScale: Double
        /// 顶部状态栏（时间、信号、电量）大致的下沿，在它上面的字都不看；按图片高度算。
        var statusBarBottom: Double
    }

    /// 金额没带正负号时才看。
    nonisolated struct DirectionWords: Codable, Equatable, Sendable {
        /// 退款；有它就是收入，不再看付款字样。
        var refund: [String]
        /// 钱进来。
        var income: [String]
        /// 钱付出去。
        var expense: [String]
    }

    nonisolated struct LabelNames: Codable, Equatable, Sendable {
        var merchant: [String]
        var fullName: [String]
        var payment: [String]
        var time: [String]
        var item: [String]
        var category: [String]
        var amount: [String]
    }

    nonisolated struct MerchantNames: Codable, Equatable, Sendable {
        /// 金额上方不当商家的状态字样。
        var skip: [String]
        /// 文字识别常认错字母的店名，写正确的写法。
        var brands: [String]
    }

    nonisolated struct WalletColors: Codable, Equatable, Sendable {
        /// 付款成功的字样，颜色在它附近取。
        var markers: [String]
        /// 微信转账页才有的字样，有就是微信，不用看颜色。
        var wechatWords: [String]
        /// 对方收了款的字样，标志在它正上方，看那里是不是微信绿。
        var iconMarkers: [String]
        /// 微信绿的色相范围，两个数，单位是度。
        var wechatHue: [Double]
        /// 取样区域里微信绿至少占多少。
        var wechatShare: Double
        /// 有颜色的像素里微信绿至少占多少。
        var wechatPurity: Double
        /// 支付宝蓝的色相范围，两个数，单位是度。
        var alipayHue: [Double]
        /// 取样区域里支付宝蓝至少占多少。
        var alipayShare: Double
    }

    nonisolated struct AccountNames: Codable, Equatable, Sendable {
        /// 付款方式里的字样对应的钱包账户模板，先列的先比。
        var wallets: [Group]
        /// 银行名里的字样对应的账户模板代码，只有中国大陆的银行。
        var banks: [Group]
    }

    /// 都按顺序比，先对上的为准。
    nonisolated struct CategoryWords: Codable, Equatable, Sendable {
        /// 支出：预置支出分类 key 和字样。
        var expense: [Group]
        /// 什么都卖的平台最常花在哪。
        var platforms: [Group]
        /// 收入：预置收入分类 key 和字样。
        var income: [Group]
        /// 页面上写的分类里太笼统的（支付宝的「日用百货」，零食、纸巾都算），不照抄。
        var vague: [String]
    }
}

// MARK: - 收到的规则能不能用

nonisolated extension ScreenshotRules {
    /// 读服务端发来的一份：缺的项用 App 自带的补上（新版 App 加了字段，服务端还没更新时）；写坏了的整份不要。
    ///
    /// - Parameter object: 规则的 JSON 对象。
    /// - Returns: 能用的规则；格式不对、有空的字样或数不合理时为 nil。
    static func merged(from object: Any) -> ScreenshotRules? {
        guard let object = object as? [String: Any],
              let bundled = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(builtIn)) as? [String: Any]
        else { return nil }
        let merged = bundled.merging(object) { old, new in
            guard let old = old as? [String: Any], let new = new as? [String: Any] else { return new }
            return old.merging(new) { _, new in new }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: merged),
              let rules = try? JSONDecoder().decode(ScreenshotRules.self, from: data),
              rules.isUsable
        else { return nil }
        return rules
    }

    /// 每组字样都有内容、没有空的，数都在合理范围里。
    ///
    /// 空的字样会让每一页都对上；服务端发布时也查同样的几条，这里再查一遍，免得坏数据让每张截图都认错。
    var isUsable: Bool {
        let lists = [
            page.paid, page.failed, page.unsupported, page.ownTransferEndings,
            direction.refund, direction.income, direction.expense,
            labels.merchant, labels.fullName, labels.payment, labels.time, labels.item, labels.category, labels.amount,
            merchant.skip, merchant.brands, wallet.markers, wallet.wechatWords, wallet.iconMarkers, category.vague
        ]
        let groups = [account.wallets, account.banks, category.expense, category.platforms, category.income]
        let words = lists + groups.flatMap { $0.map(\.keywords) }
        func isHueRange(_ range: [Double]) -> Bool {
            range.count == 2 && range[0] >= 0 && range[0] < range[1] && range[1] <= 360
        }
        return words.allSatisfy { list in
            !list.isEmpty && list.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }
            && groups.allSatisfy { list in !list.isEmpty && list.allSatisfy { !$0.key.isEmpty } }
            && (1...5).contains(amount.minScale)
            && (0...0.2).contains(amount.statusBarBottom)
            && [wallet.wechatShare, wallet.wechatPurity, wallet.alipayShare].allSatisfy { $0 > 0 && $0 <= 1 }
            && isHueRange(wallet.wechatHue)
            && isHueRange(wallet.alipayHue)
    }
}
