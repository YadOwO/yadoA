#if DEBUG
import SwiftData
import UIKit

/// App Store 宣传图用的演示场景：在隔离内存账本里写入一套演示数据，语音和 AI 对话改由本地脚本回复，不联网、不碰真实账本。
///
/// 启动参数为 `--ui-testing-in-memory --appstore-scene <场景>`，场景见 `Scene`；语言和地区跟随 `-AppleLanguages`、
/// `-AppleLocale`，分成三套演示数据（`Variant`）。出图流程见 `docs/appstore/capture.sh`，宣传视频的录制见 `docs/promo/record.sh`
/// （再加 `--promo-record`，见 `PromoRecording`）。只在 Debug 构建里存在。
///
/// 演示数据的金额是配好的：简体中文账本是人民币，本月支出合计 4,286.50（餐饮 1,526.00、购物 982.30、交通 612.00、
/// 居住 560.00、娱乐 318.20，其余 288.00），净资产 92,420.35。英文账本是美元（地区是英国时为英镑），
/// 每个金额都是人民币的一半，本月支出 2,143.25、餐饮 763.00。繁体中文账本是新台币，每个金额是人民币的 4 倍、取整到元。
/// 英文和繁体都换成不带品牌的通用账户。宣传图上引用的数字与这里保持一致。
///
/// 宣传视频里各地区的静帧另按手机地区换币种（`conversion`）：英文账本在加、澳、新西兰、新加坡、日、韩换成当地货币，
/// 繁体账本在香港换成港币；金额取当地常见的价格量级，不是真实汇率，也不进 App Store 截图。
enum AppStoreScreenshotFixture {
    /// 要截的画面。
    enum Scene: String {
        /// 记账页，没有语音卡片。
        case home
        /// 记账页上说完一句话：语音卡片显示结果，流水上的对勾和划线停住不消失。
        case voice
        /// 图表页。
        case charts
        /// 账户页。
        case accounts
        /// AI 对话页：发一张超市小票记一笔，再问这个月吃饭花了多少。
        case chat
        /// AI 点数页：已登录、有余额，充值区列出新人包和三档点数包。给 App Store Connect 的内购审核截图用，不进宣传图。
        case points
        /// 「我的」页：已登录、今天还没签到，点签到气泡会抽到一次高档点数。只给宣传视频用。
        case checkin
        /// 会员页：已登录、还不是会员，列出年付、月付两档和新人首期价。给 App Store Connect 的订阅审核截图用，不进宣传图。
        case membership
    }

    /// 当前启动参数指定的场景；没有指定或不是隔离内存启动时为 nil。
    static var scene: Scene? {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("--ui-testing-in-memory"),
              let index = arguments.firstIndex(of: "--appstore-scene"),
              arguments.indices.contains(index + 1)
        else { return nil }
        return Scene(rawValue: arguments[index + 1])
    }

    /// 是否启用截图场景。
    static var isEnabled: Bool { scene != nil }

    /// 首页的新增、删除提示和语音卡片是否停住不收起，方便截图。
    ///
    /// 录宣传视频时照常收起，动画要完整播完。
    static var holdsHighlights: Bool { scene == .voice && !PromoRecording.isEnabled }

    /// 启动时落在哪个 Tab；没有启用截图场景时为 nil，按用户设置的启动页面。
    static var initialTab: AppTab? {
        switch scene {
        case .home, .voice, .chat: .home
        case .charts: .charts
        case .accounts: .accounts
        case .points, .checkin, .membership: .profile
        case nil: nil
        }
    }

    /// 启动时是否直接打开会员页；只有会员场景打开。
    static var opensMembershipSheet: Bool { scene == .membership }

    /// 启动时「我的」Tab 已经打开的页面；只有点数场景直接停在 AI 点数页。
    static var initialProfilePath: [ProfileRoute] {
        scene == .points ? [.aiPoints] : []
    }

    /// 是否假装已经登录：点数页只有登录后才显示余额和充值区。只改界面上的登录状态，不持有任何凭证，所有真实请求照样会失败。
    ///
    /// 签到要登录；录宣传视频时按住说话也要登录，语音场景同样假装登录。
    static var signsInDemoAccount: Bool {
        switch scene {
        case .points, .checkin, .membership: true
        case .voice: PromoRecording.isEnabled
        case .home, .charts, .accounts, .chat, nil: false
        }
    }

    /// 假装登录时页头显示的昵称。
    static var demoProfile: AccountProfile {
        AccountProfile(name: text("小豆", "Bean"))
    }

    /// 演示用的账号 ID，点数和充值状态据此认为有人登录。
    private static let demoUserID = "appstore-demo"

    /// 演示账本里的「现在」。
    ///
    /// 本月的演示流水最早排到 21 天前，本月已经过了 21 天时就是真的现在；月初出图时整套数据往前挪一个月，
    /// 「现在」换成上个月最后一天的同一时刻，首页和图表没有本月数据时会自动停在上个月，一个月的流水不会挤在同一天。
    private static var demoNow: Date {
        let now = Date()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        guard calendar.component(.day, from: now) <= 21,
              let monthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: now)),
              let lastDay = calendar.date(byAdding: .day, value: -1, to: monthStart)
        else { return now }
        return lastDay.addingTimeInterval(now.timeIntervalSince(calendar.startOfDay(for: now)))
    }

    /// 三套演示数据。
    private enum Variant {
        /// 简体中文：国内银行和钱包，人民币。
        case mainland
        /// 繁体中文：台湾用语的通用账户，新台币；香港和台湾的商店页共用这一套。
        case taiwan
        /// 英文：通用账户，美元；地区是英国时为英镑。
        case english
    }

    /// 按系统首选语言选演示数据。
    private static var variant: Variant {
        let language = Locale.preferredLanguages.first ?? "zh-Hans"
        if language.hasPrefix("zh-Hant") { return .taiwan }
        return language.hasPrefix("zh") ? .mainland : .english
    }

    /// 演示数据是不是简体中文；只有简体中文用国内的银行、钱包和人民币。
    private static var isChinese: Bool { variant == .mainland }

    /// 手机地区代码，例如 `US`、`HK`；决定繁体和英文账本用哪种货币。
    private static var regionCode: String { Locale.current.region?.identifier ?? "" }

    /// 演示账本的币种。账本币种跟着最早的账户走，所以写进账户的币种就是截图上显示的币种。
    private static var currencyCode: String {
        switch variant {
        case .mainland: BookkeepingCurrency.fallbackCode
        case .taiwan: regionCode == "HK" ? "HKD" : "TWD"
        case .english: englishCurrencies[regionCode] ?? "USD"
        }
    }

    /// 英文账本按地区换的货币；没列出的地区用美元。
    private static let englishCurrencies = [
        "GB": "GBP", "CA": "CAD", "AU": "AUD", "NZ": "NZD", "SG": "SGD", "JP": "JPY", "KR": "KRW"
    ]

    /// 按演示数据选文字：简体中文、繁体中文（台湾用语）或英文。
    ///
    /// - Parameters:
    ///   - zh: 简体中文。
    ///   - en: 英文。
    /// - Returns: 当前演示数据用的文字；繁体从 `taiwanText` 查，查不到原样返回简体。
    private static func text(_ zh: String, _ en: String) -> String {
        switch variant {
        case .mainland: zh
        case .taiwan: (regionCode == "HK" ? hongKongText[zh] : nil) ?? taiwanText[zh] ?? zh
        case .english: en
        }
    }

    /// 香港和台湾说法不同的几处，香港的静帧优先用这里的。
    private static let hongKongText: [String: String] = [
        "地铁": "港鐵", "打车": "的士", "外卖": "外賣", "奶茶": "奶茶", "加油": "入油"
    ]

    /// 简体演示文字对应的繁体台湾说法。
    private static let taiwanText: [String: String] = [
        "午饭": "午餐", "晚饭": "晚餐", "咖啡": "咖啡", "火锅": "火鍋", "早餐": "早餐", "聚餐": "聚餐",
        "外卖": "外送", "烧烤": "燒烤", "奶茶": "珍奶", "超市": "超市", "衣服": "衣服", "书": "書",
        "耳机": "耳機", "地铁": "捷運", "打车": "計程車", "加油": "加油", "高铁": "高鐵", "物业费": "管理費",
        "水电": "水電費", "电影": "電影", "会员": "會員", "KTV": "KTV", "游戏": "遊戲", "水果": "水果",
        "日用品": "日用品", "话费": "電話費", "工资": "薪水", "基金收益": "基金配息", "日料": "日本料理",
        "鞋": "鞋子", "网购": "網購", "演出": "演唱會",
        "这个月吃饭花了多少": "這個月吃飯花了多少"
    ]

    /// 把配好的人民币金额换成当前演示数据的金额：简体原样，其他按 `conversion` 换算。
    ///
    /// - Parameter amount: 人民币账本里的金额。
    /// - Returns: 当前演示数据要写入的金额。
    private static func money(_ amount: Decimal) -> Decimal {
        guard variant != .mainland else { return amount }
        let (rate, scale) = conversion
        var value = amount * rate
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, scale, .plain)
        return rounded
    }

    /// 人民币金额换成当前货币时乘的倍数和保留的小数位（负数表示取整到十位、百位）。
    ///
    /// 取当地常见的价格量级，不是真实汇率：美元、英镑取一半（午饭 32 → 16），新台币乘 4 取整到元（午餐 32 → 128），
    /// 港币乘 2，加元、新加坡元乘 0.6，澳元、新西兰元乘 0.7，日元乘 40 取整到十位，韩元乘 400 取整到百位。
    private static var conversion: (rate: Decimal, scale: Int) {
        switch currencyCode {
        case "TWD": (4, 0)
        case "HKD": (2, 2)
        case "JPY": (40, -1)
        case "KRW": (400, -2)
        case "CAD", "SGD": (Decimal(string: "0.6")!, 2)
        case "AUD", "NZD": (Decimal(string: "0.7")!, 2)
        default: (Decimal(string: "0.5")!, 2)
        }
    }

    /// 金额按当前地区的货币格式写出，脚本回复里用，和 App 界面上显示的金额一个样子。
    private static func moneyText(_ amount: Decimal) -> String {
        amount.formatted(.currency(code: currencyCode).locale(Locale.current))
    }

    /// 小票上的金额显示几位小数：新台币、日元、韩元 0 位，其他 2 位。
    private static var fractionLength: Int { ["TWD", "JPY", "KRW"].contains(currencyCode) ? 0 : 2 }

    /// `money(_:)` 的字符串版本，脚本回复里的金额用它。
    private static func money(_ amount: String) -> String {
        "\(money(Decimal(string: amount)!))"
    }

    // MARK: - 演示账户

    /// 演示账户。键名按简体中文账本起；英文和繁体账本里同一个键对应 `demoAccount(_:)` 里的通用账户。
    private enum Key: CaseIterable {
        case cmb, ccb, wechat, alipay, fund, huabei, baitiao
    }

    /// 一个演示账户写进账本时的样子。
    private struct DemoAccount {
        let type: AccountType
        /// 账户模板 ID，决定图标；英文账本只用不带品牌标志的模板。
        let templateID: String?
        let name: String
        let lastFour: String?
    }

    /// 演示账户在当前语言下的类型、模板和名称：简体中文用国内常见的银行和钱包；英文、繁体不带任何品牌，宣传图上不出现别家的标志。
    /// 录宣传视频时（`PromoRecording`）简体中文也换成不带品牌的通用账户：宣传里不出现任何银行、钱包的标志。
    ///
    /// 通用账户的银行卡和信用卡不挂模板：这两类账户在列表里显示模板名，挂「其他」会显示成 Other Bank，不挂才显示 Checking 这类名字。
    private static func demoAccount(_ key: Key) -> DemoAccount {
        let isBritish = currencyCode == "GBP"
        switch variant {
        case .mainland where PromoRecording.isEnabled:
            return switch key {
            case .cmb: DemoAccount(type: .debitCard, templateID: nil, name: "工资卡", lastFour: "8821")
            case .ccb: DemoAccount(type: .debitCard, templateID: nil, name: "储蓄卡", lastFour: "0417")
            case .wechat: DemoAccount(type: .cash, templateID: nil, name: "现金", lastFour: nil)
            case .alipay: DemoAccount(type: .virtualAccount, templateID: nil, name: "电子钱包", lastFour: nil)
            case .fund: DemoAccount(type: .investment, templateID: "investment.stock", name: "证券", lastFour: nil)
            case .huabei: DemoAccount(type: .creditCard, templateID: nil, name: "信用卡", lastFour: "3305")
            case .baitiao: DemoAccount(type: .creditCard, templateID: nil, name: "联名卡", lastFour: nil)
            }
        case .mainland:
            return switch key {
            case .cmb: DemoAccount(type: .debitCard, templateID: "debitCard.cmb", name: "招商银行", lastFour: "8821")
            case .ccb: DemoAccount(type: .debitCard, templateID: "debitCard.ccb", name: "建设银行", lastFour: "0417")
            case .wechat: DemoAccount(type: .virtualAccount, templateID: "virtualAccount.wechat", name: "微信", lastFour: nil)
            case .alipay: DemoAccount(type: .virtualAccount, templateID: "virtualAccount.alipay", name: "支付宝", lastFour: nil)
            case .fund: DemoAccount(type: .investment, templateID: "investment.fund", name: "基金", lastFour: nil)
            case .huabei: DemoAccount(type: .creditCard, templateID: "creditCard.huabei", name: "花呗", lastFour: nil)
            case .baitiao: DemoAccount(type: .creditCard, templateID: "creditCard.baitiao", name: "京东白条", lastFour: nil)
            }
        case .taiwan:
            return switch key {
            case .cmb: DemoAccount(type: .debitCard, templateID: nil, name: "薪轉帳戶", lastFour: "8821")
            case .ccb: DemoAccount(type: .debitCard, templateID: nil, name: "儲蓄帳戶", lastFour: "0417")
            case .wechat: DemoAccount(type: .cash, templateID: nil, name: "現金", lastFour: nil)
            case .alipay: DemoAccount(type: .virtualAccount, templateID: nil, name: "電子支付", lastFour: nil)
            case .fund: DemoAccount(type: .investment, templateID: "investment.stock", name: "證券", lastFour: nil)
            case .huabei: DemoAccount(type: .creditCard, templateID: nil, name: "信用卡", lastFour: "3305")
            case .baitiao: DemoAccount(type: .creditCard, templateID: nil, name: "聯名卡", lastFour: nil)
            }
        case .english:
            return switch key {
            case .cmb: DemoAccount(type: .debitCard, templateID: nil, name: isBritish ? "Current Account" : "Checking", lastFour: "8821")
            case .ccb: DemoAccount(type: .debitCard, templateID: nil, name: "Savings", lastFour: "0417")
            case .wechat: DemoAccount(type: .cash, templateID: nil, name: "Cash", lastFour: nil)
            case .alipay: DemoAccount(type: .virtualAccount, templateID: nil, name: "Digital Wallet", lastFour: nil)
            case .fund: DemoAccount(type: .investment, templateID: "investment.stock", name: isBritish ? "Investments" : "Brokerage", lastFour: nil)
            case .huabei: DemoAccount(type: .creditCard, templateID: nil, name: "Credit Card", lastFour: "3305")
            case .baitiao: DemoAccount(type: .creditCard, templateID: nil, name: "Store Card", lastFour: nil)
            }
        }
    }

    /// 固定的账户 ID，脚本回复里要引用。
    private static func accountID(_ key: Key) -> UUID {
        let suffix = switch key {
        case .cmb: "000000000001"
        case .ccb: "000000000002"
        case .wechat: "000000000003"
        case .alipay: "000000000004"
        case .fund: "000000000005"
        case .huabei: "000000000006"
        case .baitiao: "000000000007"
        }
        return UUID(uuidString: "A55E7000-0000-4000-8000-\(suffix)")!
    }

    /// 今天早上那杯咖啡，语音场景里会被一句话删掉。
    private static let coffeeID = UUID(uuidString: "A55E7000-0000-4000-8000-0000000000CF")!

    /// 写入账户与近三个月的流水。
    ///
    /// 语音场景写入说话之前的状态（多一杯咖啡，没有午饭和打车）；其他场景直接是说完之后的状态，各张图的数字因此对得上。
    ///
    /// - Parameter container: 截图专用的内存容器。
    /// - Throws: 流水无法通过模型校验或容器保存失败时抛出错误。
    static func seed(in container: ModelContainer) throws {
        let isBeforeVoice = scene == .voice
        let now = demoNow
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let createdAt = calendar.date(byAdding: .day, value: -120, to: now) ?? now
        let context = ModelContext(container)
        context.autosaveEnabled = false

        // 说完那句话之后的余额（人民币金额，其他币种按 `money(_:)` 换算）；说之前微信多 14（付了午饭 32、退回咖啡 18），支付宝多 28（打车）
        let balances: [(Key, Decimal)] = [
            (.cmb, Decimal(string: "48230.35")!),
            (.ccb, 21_600),
            (.wechat, isBeforeVoice ? 2_394 : 2_380),
            (.alipay, isBeforeVoice ? 5_418 : 5_390),
            (.fund, 25_000),
            (.huabei, 6_220),
            (.baitiao, 3_960)
        ]
        for (key, balance) in balances {
            let account = demoAccount(key)
            context.insert(Account(
                id: accountID(key),
                typeRawValue: account.type.rawValue,
                templateID: account.templateID,
                name: account.name,
                note: nil,
                lastFourDigits: account.lastFour,
                balance: money(balance),
                currencyCode: currencyCode,
                createdAt: createdAt,
                updatedAt: now
            ))
        }
        context.insert(BookkeepingPreference(defaultAccountID: accountID(.wechat)))

        // 本月：day 是距今天几天，月初不够时都落在 1 号，合计不受今天是几号影响
        let todayDay = calendar.component(.day, from: now)
        let thisMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now
        func currentDate(_ offset: Int) -> Date {
            let day = max(1, todayDay - offset)
            return calendar.date(byAdding: .day, value: day - 1, to: thisMonth) ?? now
        }
        // 往月：day 是几号
        func pastDate(monthsAgo: Int, day: Int) -> Date {
            let month = calendar.date(byAdding: .month, value: -monthsAgo, to: thisMonth) ?? thisMonth
            let days = calendar.range(of: .day, in: .month, for: month)?.count ?? 28
            return calendar.date(byAdding: .day, value: min(day, days) - 1, to: month) ?? month
        }

        var index = 0
        func insert(_ row: Row, on date: Date, id: UUID = UUID(), savedAt: Date? = nil) throws {
            index += 1
            let day = TransactionDay.encode(date, calendar: calendar)
            // 同一天里按写入顺序排，越晚写的越靠上；今天的不能晚于现在
            let saved = savedAt ?? min(
                calendar.startOfDay(for: date).addingTimeInterval(8 * 3600 + Double(index) * 60),
                now.addingTimeInterval(-3600 - Double(index))
            )
            let note = text(row.zh, row.en)
            let amount = money(Decimal(string: row.amount)!)
            let transaction = row.isIncome
                ? try AccountTransaction.validatingIncome(
                    id: id, accountID: accountID(row.account), categoryKey: row.category,
                    amount: amount, currencyCode: currencyCode, transactionDay: day, note: note, savedAt: saved
                )
                : try AccountTransaction.validatingExpense(
                    id: id, accountID: accountID(row.account), categoryKey: row.category,
                    amount: amount, currencyCode: currencyCode, transactionDay: day, note: note, savedAt: saved
                )
            context.insert(transaction)
        }

        for row in currentMonth { try insert(row, on: currentDate(row.day)) }
        if isBeforeVoice {
            try insert(
                Row(0, dining, "咖啡", "Coffee", "18", .wechat),
                on: now, id: coffeeID, savedAt: now.addingTimeInterval(-3 * 3600)
            )
        } else {
            for row in voiceRows { try insert(row, on: now, savedAt: now.addingTimeInterval(-600)) }
        }
        for row in lastMonth { try insert(row, on: pastDate(monthsAgo: 1, day: row.day)) }
        for row in twoMonthsAgo { try insert(row, on: pastDate(monthsAgo: 2, day: row.day)) }

        try context.alignOpeningBalancesWithBalances()
        try context.save()
    }

    // MARK: - 流水

    /// 一笔演示流水。
    private struct Row {
        /// 本月为距今天几天，往月为几号。
        let day: Int
        let category: String
        let zh: String
        let en: String
        let amount: String
        let account: Key
        var isIncome = false

        init(_ day: Int, _ category: String, _ zh: String, _ en: String, _ amount: String, _ account: Key, income: Bool = false) {
            self.day = day
            self.category = category
            self.zh = zh
            self.en = en
            self.amount = amount
            self.account = account
            isIncome = income
        }
    }

    private static let dining = ExpenseCategory.dining.rawValue
    private static let shopping = ExpenseCategory.shopping.rawValue
    private static let transport = ExpenseCategory.transportation.rawValue
    private static let housing = ExpenseCategory.housing.rawValue
    private static let fun = ExpenseCategory.entertainment.rawValue
    private static let daily = ExpenseCategory.dailyNecessities.rawValue
    private static let phone = ExpenseCategory.communication.rawValue
    private static let salary = IncomeCategory.salary.rawValue
    private static let returns = IncomeCategory.investment.rawValue

    /// 那句话记下的两笔：午饭和打车。
    private static let voiceRows: [Row] = [
        Row(0, dining, "午饭", "Lunch", "32", .wechat),
        Row(0, transport, "打车", "Taxi", "28", .alipay)
    ]

    /// 本月除那句话以外的流水。
    private static let currentMonth: [Row] = [
        // 餐饮，加上午饭共 1,526.00
        Row(1, dining, "晚饭", "Dinner", "68", .wechat),
        Row(2, dining, "午饭", "Lunch", "28", .alipay),
        Row(3, dining, "咖啡", "Coffee", "22", .wechat),
        Row(3, dining, "火锅", "Hot pot", "186", .cmb),
        Row(4, dining, "早餐", "Breakfast", "12", .alipay),
        Row(5, dining, "午饭", "Lunch", "35", .wechat),
        Row(6, dining, "聚餐", "Team dinner", "268", .cmb),
        Row(6, dining, "午饭", "Lunch", "32", .wechat),
        Row(7, dining, "外卖", "Takeout", "45.50", .alipay),
        Row(8, dining, "午饭", "Lunch", "30", .wechat),
        Row(9, dining, "咖啡", "Coffee", "26", .wechat),
        Row(10, dining, "晚饭", "Dinner", "72", .wechat),
        Row(11, dining, "午饭", "Lunch", "34", .alipay),
        Row(11, dining, "咖啡", "Coffee", "25", .wechat),
        Row(12, dining, "烧烤", "BBQ", "132", .cmb),
        Row(13, dining, "早餐", "Breakfast", "9.50", .alipay),
        Row(13, dining, "晚饭", "Dinner", "70", .wechat),
        Row(14, dining, "午饭", "Lunch", "31", .wechat),
        Row(15, dining, "奶茶", "Bubble tea", "18", .alipay),
        Row(15, dining, "晚饭", "Dinner", "76", .wechat),
        Row(16, dining, "晚饭", "Dinner", "88", .wechat),
        Row(17, dining, "午饭", "Lunch", "29", .wechat),
        Row(18, dining, "咖啡", "Coffee", "24", .wechat),
        Row(18, dining, "午饭", "Lunch", "30", .alipay),
        Row(19, dining, "晚饭", "Dinner", "56", .alipay),
        Row(20, dining, "午饭", "Lunch", "33", .wechat),
        Row(21, dining, "早餐", "Breakfast", "14", .alipay),
        // 购物 982.30
        Row(1, shopping, "超市", "Groceries", "126.40", .cmb),
        Row(5, shopping, "衣服", "Clothes", "399", .huabei),
        Row(12, shopping, "书", "Books", "68", .alipay),
        Row(16, shopping, "耳机", "Headphones", "269", .huabei),
        Row(19, shopping, "超市", "Groceries", "119.90", .cmb),
        // 交通，加上打车共 612.00
        Row(1, transport, "地铁", "Subway", "4", .alipay),
        Row(3, transport, "地铁", "Subway", "4", .alipay),
        Row(4, transport, "打车", "Taxi", "36", .alipay),
        Row(7, transport, "加油", "Gas", "320", .cmb),
        Row(10, transport, "地铁", "Subway", "8", .alipay),
        Row(13, transport, "打车", "Taxi", "42", .alipay),
        Row(15, transport, "高铁", "Train", "130", .alipay),
        Row(17, transport, "地铁", "Subway", "4", .alipay),
        Row(20, transport, "打车", "Taxi", "36", .alipay),
        // 居住 560.00
        Row(6, housing, "物业费", "HOA fee", "380", .ccb),
        Row(14, housing, "水电", "Utilities", "180", .ccb),
        // 娱乐 318.20
        Row(2, fun, "电影", "Movie", "76", .wechat),
        Row(8, fun, "会员", "Membership", "25", .alipay),
        Row(11, fun, "KTV", "Karaoke", "158", .wechat),
        Row(17, fun, "游戏", "Game", "59.20", .alipay),
        // 日用 168.00、通讯 120.00
        Row(2, daily, "水果", "Fruit", "23.50", .alipay),
        Row(9, daily, "日用品", "Household", "86.90", .cmb),
        Row(20, daily, "水果", "Fruit", "57.60", .alipay),
        Row(10, phone, "话费", "Phone bill", "120", .alipay),
        // 收入
        Row(7, salary, "工资", "Salary", "12500", .cmb, income: true),
        Row(12, returns, "基金收益", "Dividends", "186.20", .fund, income: true)
    ]

    /// 上个月，餐饮 1,736.00。
    private static let lastMonth: [Row] = [
        Row(2, dining, "午饭", "Lunch", "36", .wechat),
        Row(5, dining, "聚餐", "Team dinner", "298", .cmb),
        Row(8, dining, "火锅", "Hot pot", "212", .cmb),
        Row(11, dining, "晚饭", "Dinner", "86", .wechat),
        Row(14, dining, "外卖", "Takeout", "52", .alipay),
        Row(17, dining, "午饭", "Lunch", "34", .wechat),
        Row(19, dining, "咖啡", "Coffee", "28", .wechat),
        Row(21, dining, "烧烤", "BBQ", "168", .cmb),
        Row(23, dining, "晚饭", "Dinner", "94", .wechat),
        Row(25, dining, "早餐", "Breakfast", "16", .alipay),
        Row(27, dining, "日料", "Sushi", "712", .cmb),
        Row(4, shopping, "超市", "Groceries", "186.50", .cmb),
        Row(10, shopping, "鞋", "Shoes", "599", .huabei),
        Row(20, shopping, "超市", "Groceries", "154.50", .cmb),
        Row(26, shopping, "网购", "Online order", "300", .baitiao),
        Row(3, transport, "加油", "Gas", "300", .cmb),
        Row(9, transport, "打车", "Taxi", "48", .alipay),
        Row(16, transport, "地铁", "Subway", "12", .alipay),
        Row(22, transport, "高铁", "Train", "220", .alipay),
        Row(6, housing, "物业费", "HOA fee", "380", .ccb),
        Row(14, housing, "水电", "Utilities", "180", .ccb),
        Row(12, fun, "电影", "Movie", "90", .wechat),
        Row(24, fun, "演出", "Concert", "170", .wechat),
        Row(7, daily, "日用品", "Household", "128", .cmb),
        Row(18, daily, "水果", "Fruit", "82", .alipay),
        Row(10, phone, "话费", "Phone bill", "120", .alipay),
        Row(15, salary, "工资", "Salary", "12500", .cmb, income: true),
        Row(15, returns, "基金收益", "Dividends", "152.60", .fund, income: true)
    ]

    /// 两个月前，餐饮 1,610.00。
    private static let twoMonthsAgo: [Row] = [
        Row(3, dining, "午饭", "Lunch", "32", .wechat),
        Row(6, dining, "火锅", "Hot pot", "198", .cmb),
        Row(9, dining, "晚饭", "Dinner", "78", .wechat),
        Row(12, dining, "聚餐", "Team dinner", "326", .cmb),
        Row(15, dining, "外卖", "Takeout", "48", .alipay),
        Row(18, dining, "晚饭", "Dinner", "92", .wechat),
        Row(21, dining, "烧烤", "BBQ", "146", .cmb),
        Row(24, dining, "午饭", "Lunch", "35", .wechat),
        Row(27, dining, "日料", "Sushi", "655", .cmb),
        Row(5, shopping, "超市", "Groceries", "168", .cmb),
        Row(13, shopping, "衣服", "Clothes", "459", .huabei),
        Row(23, shopping, "超市", "Groceries", "233", .cmb),
        Row(4, transport, "加油", "Gas", "310", .cmb),
        Row(11, transport, "打车", "Taxi", "52", .alipay),
        Row(20, transport, "高铁", "Train", "178", .alipay),
        Row(6, housing, "物业费", "HOA fee", "380", .ccb),
        Row(14, housing, "水电", "Utilities", "180", .ccb),
        Row(16, fun, "电影", "Movie", "80", .wechat),
        Row(26, fun, "游戏", "Game", "110", .alipay),
        Row(8, daily, "日用品", "Household", "112", .cmb),
        Row(19, daily, "水果", "Fruit", "68", .alipay),
        Row(10, phone, "话费", "Phone bill", "120", .alipay),
        Row(15, salary, "工资", "Salary", "12500", .cmb, income: true)
    ]

    // MARK: - 脚本回复

    /// 代替真实 AI 服务的会话接口：按场景依次返回写好的工具调用和回复，执行仍走 App 自己的本地逻辑。
    ///
    /// - Returns: 当前场景的脚本接口；没有脚本的场景收到请求时按服务不可用处理。
    static func makeAPI() -> VoiceSessionTurnSending {
        let today = dateString(demoNow)
        var responses: [VoiceSessionTurnResponse] = []
        switch scene {
        case .voice:
            responses = [.toolCalls([
                createCall("c1", money("32"), .wechat, dining, text("午饭", "Lunch"), today),
                createCall("c2", money("28"), .alipay, transport, text("打车", "Taxi"), today),
                .deleteTransaction(id: "c3", input: VoiceDeleteTransactionInput(id: coffeeID.uuidString))
            ], canFinishLocally: true)]
        case .chat:
            let monthStart = dateString(
                Calendar(identifier: .gregorian).date(
                    from: Calendar(identifier: .gregorian).dateComponents([.year, .month], from: demoNow)
                ) ?? demoNow
            )
            responses = [
                .toolCalls([createCall("c1", money("81.40"), .wechat, shopping, text("超市", "Groceries"), today)], canFinishLocally: true),
                .toolCalls([.summarizeTransactions(id: "c2", input: VoiceSummarizeTransactionsInput(
                    filter: VoiceTransactionFilter(dateFrom: monthStart, dateTo: today, type: .expense, categoryIds: [dining])
                ))], canFinishLocally: false),
                .reply(text: diningReply)
            ]
        case .home, .charts, .accounts, .points, .checkin, .membership, nil:
            break
        }
        return ScriptedVoiceAPI(responses: responses)
    }

    /// 对话场景里回答「这个月吃饭花了多少」：本月餐饮合计和最大的一笔聚餐，金额由流水算出，和图上的数字一致。
    private static var diningReply: String {
        let rows = (currentMonth + voiceRows).filter { $0.category == dining }
        let total = moneyText(rows.reduce(Decimal(0)) { $0 + money(Decimal(string: $1.amount)!) })
        let largest = moneyText(money(Decimal(string: "268")!))
        return switch variant {
        case .mainland: "这个月吃饭一共花了 \(total)，最大的一笔是聚餐 \(largest)。"
        case .taiwan: "這個月吃飯一共花了 \(total)，最大的一筆是聚餐 \(largest)。"
        case .english: "You've spent \(total) on dining this month. The largest was a team dinner at \(largest)."
        }
    }

    /// 语音场景说的那句话：记午饭和打车，删掉早上的咖啡；和 `makeAPI()` 的脚本回复对应。
    static var voiceSentence: String {
        switch variant {
        // 录宣传视频时账户不带品牌，这句话也不提微信
        case .mainland: PromoRecording.isEnabled ? "午饭 32 付现金，打车 28，早上那杯咖啡删掉" : "午饭 32 微信付，打车 28，早上那杯咖啡删掉"
        case .taiwan: "午餐 128 付現，計程車 112，早上咖啡刪掉"
        case .english: "Lunch 16 in cash, taxi 14, and delete this morning's coffee"
        }
    }

    /// 会话创建好以后，按场景替用户说话或发图。
    ///
    /// - Parameter voice: 根导航持有的语音状态，会话已经创建。
    static func play(on voice: VoiceBookkeepingState) async {
        guard let scene, let session = voice.session else { return }
        switch scene {
        case .voice:
            // 录宣传视频时由 UI 自动化按住麦克风说这句话（`PromoSpeechRecognizer`），这里不替用户说
            guard !PromoRecording.isEnabled else { return }
            // 等记账页出现，新增和删除的提示才会标到流水上
            try? await Task.sleep(for: .seconds(1.5))
            await session.send(voiceSentence)
        case .chat:
            voice.isChatPresented = true
            try? await Task.sleep(for: .seconds(1))
            let data = receiptJPEG()
            if let fileName = try? AIChatImageStore.production.save(data) {
                await session.send("", images: [VoiceImageUpload(fileName: fileName, data: data)], scope: .chat)
            }
            try? await Task.sleep(for: .milliseconds(400))
            await session.send(
                text("这个月吃饭花了多少", "How much did I spend on food this month?"),
                scope: .chat
            )
        case .home, .charts, .accounts, .points, .checkin, .membership:
            break
        }
    }

    private static func createCall(
        _ id: String, _ amount: String, _ account: Key, _ category: String, _ note: String, _ date: String
    ) -> VoiceToolCall {
        .createTransaction(id: id, input: VoiceCreateTransactionInput(
            type: .expense, amount: amount, accountId: accountID(account).uuidString,
            categoryId: category, date: date, note: note, inferredFields: []
        ))
    }

    private static func dateString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// 画一张放在桌上的超市小票，当作用户拍的照片。
    private static func receiptJPEG() -> Data {
        let size = CGSize(width: 900, height: 1200)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        // 合计要等于对话场景记下的那笔：人民币 81.40，美元/英镑 40.70，新台币 326
        let lines: [(String, String)] = switch variant {
        case .mainland: [("牛奶", "15.80"), ("鸡蛋", "12.90"), ("西兰花", "8.60"), ("苹果", "21.20"), ("纸巾", "22.90")]
        case .taiwan: [("牛奶", "63"), ("雞蛋", "52"), ("花椰菜", "34"), ("蘋果", "85"), ("衛生紙", "92")]
        case .english: [("Milk", "7.90"), ("Eggs", "6.45"), ("Broccoli", "4.30"), ("Apples", "10.60"), ("Tissues", "11.45")]
        }
        let receiptText: (shop: String, total: String, paid: String, thanks: String) = switch variant {
        case .mainland: ("鲜丰超市", "合计", PromoRecording.isEnabled ? "现金" : "微信支付", "谢谢惠顾")
        case .taiwan: ("鮮豐超市", "合計", "現金", "謝謝光臨")
        case .english: ("FRESH MART", "TOTAL", "CASH", "THANK YOU")
        }
        let image = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let cg = renderer.cgContext
            // 桌面
            let colors = [UIColor(red: 0.80, green: 0.76, blue: 0.69, alpha: 1).cgColor,
                          UIColor(red: 0.69, green: 0.64, blue: 0.56, alpha: 1).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            }
            // 小票
            cg.translateBy(x: size.width / 2, y: size.height / 2)
            cg.rotate(by: -0.05)
            let paper = CGRect(x: -280, y: -500, width: 560, height: 1000)
            cg.setShadow(offset: CGSize(width: 0, height: 18), blur: 30, color: UIColor.black.withAlphaComponent(0.25).cgColor)
            UIColor(red: 1, green: 0.99, blue: 0.97, alpha: 1).setFill()
            cg.fill(paper)
            cg.setShadow(offset: .zero, blur: 0)

            let ink = UIColor(white: 0.18, alpha: 1)
            let mono = UIFont.monospacedSystemFont(ofSize: 30, weight: .regular)
            let bold = UIFont.monospacedSystemFont(ofSize: 34, weight: .bold)
            let centered = NSMutableParagraphStyle()
            centered.alignment = .center
            func draw(_ text: String, _ font: UIFont, at y: CGFloat, align: NSTextAlignment = .left) {
                let style = NSMutableParagraphStyle()
                style.alignment = align
                (text as NSString).draw(
                    in: CGRect(x: paper.minX + 50, y: y, width: paper.width - 100, height: 50),
                    withAttributes: [.font: font, .foregroundColor: ink, .paragraphStyle: style]
                )
            }
            draw(receiptText.shop, UIFont.systemFont(ofSize: 44, weight: .bold), at: paper.minY + 60, align: .center)
            draw(dateString(demoNow) + "  12:46", mono, at: paper.minY + 130, align: .center)
            let dash = String(repeating: "-", count: 26)
            draw(dash, mono, at: paper.minY + 190, align: .center)
            for (i, line) in lines.enumerated() {
                let y = paper.minY + 250 + CGFloat(i) * 62
                draw(line.0, mono, at: y)
                draw(line.1, mono, at: y, align: .right)
            }
            draw(dash, mono, at: paper.minY + 570, align: .center)
            draw(receiptText.total, bold, at: paper.minY + 630)
            let total = money(Decimal(string: "81.40")!).formatted(
                .number.precision(.fractionLength(fractionLength)).grouping(.never).locale(Locale(identifier: "en_US"))
            )
            draw(total, bold, at: paper.minY + 630, align: .right)
            draw(receiptText.paid, mono, at: paper.minY + 700)
            draw(total, mono, at: paper.minY + 700, align: .right)
            draw(receiptText.thanks, mono, at: paper.minY + 860, align: .center)
        }
        return image.jpegData(compressionQuality: 0.85) ?? Data()
    }
}

/// 按顺序返回写好的响应，不联网。
private final class ScriptedVoiceAPI: VoiceSessionTurnSending {
    private var responses: [VoiceSessionTurnResponse]

    init(responses: [VoiceSessionTurnResponse]) {
        self.responses = responses
    }

    func send(
        _ request: VoiceSessionTurnRequest,
        turnID: UUID,
        tier: AIModelTier?,
        trace: VoiceRequestTrace
    ) async throws -> VoiceSessionTurnResponse {
        // 稍等一下，处理中的状态和真实请求一样会出现
        try? await Task.sleep(for: .milliseconds(300))
        guard !responses.isEmpty else { throw VoiceSessionAPIError.serviceUnavailable }
        return responses.removeFirst()
    }
}

// MARK: - 点数页

extension AppStoreScreenshotFixture {
    /// 点数场景的余额：够用一阵、又不至于多到不像新用户。
    private static let demoBalance = 86

    /// 点数场景用的点数状态：余额来自本地假接口，不联网。
    ///
    /// 签到场景今天还没签，录宣传视频时演示账号已经同意过「AI 记账说明」、看过签到引导，按住说话和签到都不会先弹说明。
    ///
    /// - Returns: 认为演示账号已登录的点数状态。
    static func makePointsStore() -> AIPointsStore {
        let store = AIPointsStore(
            api: DemoBillingAPI(balance: demoBalance, offersCheckIn: scene == .checkin),
            currentUserID: { demoUserID }
        )
        if PromoRecording.isEnabled {
            store.setAIProcessingConsented(true)
            store.markCheckInGuideShown()
        }
        return store
    }

    /// 点数场景用的充值状态：商品列表和 StoreKit 都是本地假数据，点了购买也不会真的付款。
    ///
    /// - Parameter aiPoints: 同一场景的点数状态。
    /// - Returns: 列出新人包和三档点数包的充值状态。
    static func makePointsShop(aiPoints: AIPointsStore) -> AIPointsShop {
        AIPointsShop(
            api: DemoStoreAPI(),
            storeKit: DemoStoreKit(isChinese: isChinese),
            currentUserID: { demoUserID },
            didCredit: { await aiPoints.refresh() }
        )
    }

    /// 点数包的 sku 和点数，与 yado_ai `src/config/store.ts` 一致；新人包排第一。
    fileprivate static let demoPacks: [(sku: String, points: Int)] = [
        ("points_starter", 100), ("points_s", 60), ("points_m", 180), ("points_l", 450)
    ]

    /// 商品 ID：`<Bundle ID>.<sku>`，和服务端、App Store Connect 的规则一样。
    fileprivate static func productID(_ sku: String) -> String {
        "\(Bundle.main.bundleIdentifier ?? "top.yado1225.yadoA").\(sku)"
    }
}

/// 点数场景的点数接口：只回余额和空流水，其余一律按网络不可用处理。
///
/// 签到场景另外回签到状态（已连签 5 天、今天还没签），签到固定抽到 18 点（高于 16 点算高档，有闪光和余震）。
private final class DemoBillingAPI: AIBillingFetching {
    private var balance: Int

    /// 是否提供签到；只有签到场景为 true。
    private let offersCheckIn: Bool

    /// 今天的签到记录；签过以后才有。
    private var todayCheckIn: AICheckInRecord?

    init(balance: Int, offersCheckIn: Bool) {
        self.balance = balance
        self.offersCheckIn = offersCheckIn
    }

    func fetchWallet() async throws -> AIWallet { AIWallet(balance: balance) }
    func fetchEntries(cursor: String?) async throws -> AICreditEntryPage { AICreditEntryPage(entries: [], nextCursor: nil) }
    func fetchModelTiers() async throws -> AIModelTierList { throw AIBillingAPIError.network }

    func fetchCheckInStatus() async throws -> AICheckInStatus {
        guard offersCheckIn else { throw AIBillingAPIError.network }
        return AICheckInStatus(
            date: Self.today,
            checkedIn: todayCheckIn != nil,
            checkIn: todayCheckIn,
            minPoints: 4,
            maxPoints: 20,
            validHours: 24,
            streak: todayCheckIn == nil ? 5 : 6
        )
    }

    func checkIn(useCard: Bool) async throws -> AICheckInResult {
        guard offersCheckIn else { throw AIBillingAPIError.network }
        let now = Date()
        let expiresAt = now.addingTimeInterval(24 * 3600)
        let points = 18
        balance += points
        todayCheckIn = AICheckInRecord(points: points, streak: 6, createdAt: now, expiresAt: expiresAt)
        return AICheckInResult(
            date: Self.today, points: points, isBonus: true, isDuplicate: false, balance: balance,
            streak: 6, createdAt: now, expiresAt: expiresAt
        )
    }

    /// 今天的日期，`YYYY-MM-DD`。
    private static var today: String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    func fetchCheckInHistory(month: String) async throws -> AICheckInMonth { throw AIBillingAPIError.network }
    func openCheckInGift(id: String, seq: Int) async throws -> AICheckInGiftOpenResult { throw AIBillingAPIError.network }
    func resetCheckInForTesting(_ options: AICheckInResetOptions) async throws -> AICheckInStatus { throw AIBillingAPIError.network }
}

/// 点数场景的商品接口：列出新人包（还剩 14 天）和三档点数包，价值锚点是最小的一档；不接受上传交易。
private final class DemoStoreAPI: AIStorePurchasing {
    func fetchStoreCatalog(storefront: String?) async throws -> AIStoreCatalog {
        let items = AppStoreScreenshotFixture.demoPacks.map { pack in
            pack.sku == "points_starter"
                ? AIStoreItem(
                    productID: AppStoreScreenshotFixture.productID(pack.sku),
                    points: pack.points,
                    promotion: .starter,
                    promotionEndsAt: Date().addingTimeInterval(14 * 86_400 - 3_600)
                )
                : AIStoreItem(productID: AppStoreScreenshotFixture.productID(pack.sku), points: pack.points)
        }
        return AIStoreCatalog(
            isEnabled: true,
            appAccountToken: UUID(uuidString: "A55E7000-0000-4000-8000-0000000000AA"),
            items: items,
            valueAnchorProductID: AppStoreScreenshotFixture.productID("points_s")
        )
    }

    func submitPurchase(signedTransaction: String) async throws -> AIStorePurchaseResult {
        throw AIStoreUploadError.billing(.network)
    }
}

/// 点数场景的 StoreKit：按语言给出 App Store Connect 里定的价格（中国大陆 ¥1/6/18/45，美国 $0.99/0.99/2.99/6.99），购买一律当作取消。
private final class DemoStoreKit: AIStoreKitProviding {
    private let isChinese: Bool

    init(isChinese: Bool) {
        self.isChinese = isChinese
    }

    func products(for ids: [String]) async throws -> [AIStoreProduct] {
        let prices: [String: (cny: Decimal, usd: Decimal)] = [
            "points_starter": (1, Decimal(string: "0.99")!),
            "points_s": (6, Decimal(string: "0.99")!),
            "points_m": (18, Decimal(string: "2.99")!),
            "points_l": (45, Decimal(string: "6.99")!)
        ]
        let currency = isChinese ? "CNY" : "USD"
        let locale = Locale(identifier: isChinese ? "zh_CN" : "en_US")
        return AppStoreScreenshotFixture.demoPacks.compactMap { pack in
            guard let price = prices[pack.sku] else { return nil }
            let amount = isChinese ? price.cny : price.usd
            return AIStoreProduct(
                id: AppStoreScreenshotFixture.productID(pack.sku),
                displayName: isChinese ? "\(pack.points) 点" : "\(pack.points) Points",
                displayPrice: amount.formatted(.currency(code: currency).locale(locale)),
                price: amount,
                currencyCode: currency,
                priceLocale: locale
            )
        }
        .filter { ids.contains($0.id) }
    }

    func purchase(productID: String, appAccountToken: UUID?) async throws -> AIStoreKitPurchaseOutcome { .cancelled }
    func unfinishedTransactions() async -> [AIStoreTransaction] { [] }

    func observeTransactionUpdates(_ handler: @escaping @MainActor (AIStoreTransaction) async -> Void) -> Task<Void, Never> {
        Task {}
    }

    func storefrontCountryCode() async -> String? { isChinese ? "CHN" : "USA" }
}

// MARK: - 会员页

extension AppStoreScreenshotFixture {
    /// 会员场景用的会员状态：会员页和 StoreKit 都是本地假数据，还不是会员、有新人首期优惠资格，点了开通也不会真的付款。
    ///
    /// 缓存和开发页的会员开关存在单独的存储里，每次启动清空，不受这台模拟器上次调试留下的状态影响。
    ///
    /// - Returns: 认为演示账号已登录、还不是会员的会员状态。
    static func makeMembershipStore() -> MembershipStore {
        let suiteName = "yadoA.appstore-screenshot.membership"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.removePersistentDomain(forName: suiteName)
        return MembershipStore(
            api: DemoMembershipAPI(),
            storeKit: DemoMembershipStoreKit(isChinese: isChinese),
            deliver: { _ in .deferred(nil) },
            currentUserID: { demoUserID },
            defaults: defaults
        )
    }

    /// 会员的两档，顺序和 yado_ai `STORE_MEMBERSHIPS` 一致：年付在前。
    fileprivate static let demoMembershipPlans: [(sku: String, period: AIMembershipPeriod)] = [
        ("member_yearly", .year), ("member_monthly", .month)
    ]
}

/// 会员场景的会员接口：开放会员、还不是会员，每月送 300 点。
private final class DemoMembershipAPI: AIMembershipFetching {
    func fetchMembershipPage() async throws -> AIMembershipPage {
        page(appAccountToken: UUID(uuidString: "A55E7000-0000-4000-8000-0000000000AA"))
    }

    func fetchGuestMembershipPage(region: ServerRegion) async throws -> AIMembershipPage {
        page(appAccountToken: nil)
    }

    /// 会员页：两档、每月 300 点、还不是会员；未登录时不带 appAccountToken。
    private func page(appAccountToken: UUID?) -> AIMembershipPage {
        AIMembershipPage(
            isEnabled: true,
            appAccountToken: appAccountToken,
            plans: AppStoreScreenshotFixture.demoMembershipPlans.map {
                AIMembershipPlan(productID: AppStoreScreenshotFixture.productID($0.sku), period: $0.period)
            },
            monthlyPoints: MembershipStore.defaultMonthlyPoints,
            membership: nil
        )
    }
}

/// 会员场景的 StoreKit：按语言给出 App Store Connect 里定的价格和新人首期价（中国大陆月付 ¥18、首月 ¥6，年付 ¥128、首年 ¥88；
/// 美国 $4.99、首月 $1.99，$34.99、首年 $24.99），都有首期优惠资格，没有有效订阅，购买一律当作取消。
private final class DemoMembershipStoreKit: AIStoreKitProviding {
    private let isChinese: Bool

    init(isChinese: Bool) {
        self.isChinese = isChinese
    }

    func products(for ids: [String]) async throws -> [AIStoreProduct] {
        let prices: [String: (cny: (Decimal, Decimal), usd: (Decimal, Decimal))] = [
            "member_monthly": ((18, 6), (Decimal(string: "4.99")!, Decimal(string: "1.99")!)),
            "member_yearly": ((128, 88), (Decimal(string: "34.99")!, Decimal(string: "24.99")!))
        ]
        let currency = isChinese ? "CNY" : "USD"
        let locale = Locale(identifier: isChinese ? "zh_CN" : "en_US")
        let format = { (amount: Decimal) in amount.formatted(.currency(code: currency).locale(locale)) }
        return AppStoreScreenshotFixture.demoMembershipPlans.compactMap { plan in
            guard let price = prices[plan.sku] else { return nil }
            let (regular, intro) = isChinese ? price.cny : price.usd
            let unit: AIStoreProduct.PeriodUnit = plan.period == .year ? .year : .month
            return AIStoreProduct(
                id: AppStoreScreenshotFixture.productID(plan.sku),
                displayName: plan.period == .year ? text("会员·年付", "Plus Yearly") : text("会员·月付", "Plus Monthly"),
                displayPrice: format(regular),
                price: regular,
                currencyCode: currency,
                priceLocale: locale,
                subscriptionPeriod: (unit: unit, value: 1),
                introOffer: AIStoreIntroOffer(displayPrice: format(intro), unit: unit, value: 1, periodCount: 1, paymentMode: .payUpFront)
            )
        }
        .filter { ids.contains($0.id) }
    }

    /// 和 `AppStoreScreenshotFixture.text(_:_:)` 一样按演示语言取文案。
    private func text(_ zh: String, _ en: String) -> String { isChinese ? zh : en }

    func purchase(productID: String, appAccountToken: UUID?) async throws -> AIStoreKitPurchaseOutcome { .cancelled }
    func unfinishedTransactions() async -> [AIStoreTransaction] { [] }

    func observeTransactionUpdates(_ handler: @escaping @MainActor (AIStoreTransaction) async -> Void) -> Task<Void, Never> {
        Task {}
    }

    func storefrontCountryCode() async -> String? { isChinese ? "CHN" : "USA" }
    func isEligibleForIntroOffer(productID: String) async -> Bool { true }
}
#endif
