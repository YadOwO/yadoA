import Foundation

/// 本机识别猜分类用的关键词：商家名、商品说明里有这些字就归到对应的预置分类。
///
/// 只在没记过这个商家、页面也没写分类时才用；顺序就是优先级，先出现的先比。
/// 「美团」「抖音」这种什么都卖的平台不放进来，先靠商品说明（「必胜汉堡-美团App」）来猜，都没有才按 `platforms`；
/// 纯数字的（「12306」「711」）也不放，商品说明里的订单号会碰上。
nonisolated enum ScreenshotCategoryKeywords {
    /// 支出：（关键词，预置支出分类 key）。
    static let expense: [(keywords: [String], key: String)] = [
        (["美团外卖", "饿了么", "外卖", "餐饮", "餐厅", "饭店", "食堂", "小吃", "快餐", "火锅", "烧烤", "面馆", "米线", "麻辣烫",
          "咖啡", "奶茶", "茶饮", "饮品", "甜品", "面包", "蛋糕", "烘焙", "汉堡", "披萨", "炸鸡",
          "星巴克", "Starbucks", "瑞幸", "luckin", "coffee", "库迪", "麦当劳", "肯德基", "KFC", "必胜客", "汉堡王", "德克士", "塔斯汀", "华莱士", "海底捞", "西贝",
          "喜茶", "奈雪", "蜜雪冰城", "茶百道", "古茗", "沪上阿姨", "霸王茶姬", "一点点", "CoCo", "书亦", "益禾堂"], "dining"),
        (["加油", "中国石化", "中石化", "中国石油", "中石油", "壳牌", "停车", "洗车", "ETC", "充电桩", "特来电", "星星充电", "汽车"],
         "automotive"),
        (["滴滴", "打车", "出行", "地铁", "公交", "高德", "曹操", "T3出行", "花小猪", "铁路", "火车", "高铁", "航空", "机票",
          "哈啰", "青桔", "单车", "一嗨"], "transportation"),
        (["话费", "流量", "宽带", "中国移动", "中国联通", "中国电信"], "communication"),
        (["电费", "水费", "燃气", "物业", "房租", "租金", "国家电网", "南方电网", "自如", "贝壳"], "housing"),
        (["超市", "便利", "罗森", "全家", "7-Eleven", "美宜佳", "盒马", "永辉", "沃尔玛", "山姆", "大润发", "物美",
          "朴朴", "叮咚", "多多买菜", "美团优选", "生鲜", "水果", "菜市场", "日用"], "dailyNecessities"),
        (["优衣库", "UNIQLO", "ZARA", "H&M", "服饰", "服装", "男装", "女装", "鞋", "安踏", "李宁", "耐克", "Nike", "阿迪达斯"],
         "clothing"),
        (["医院", "药房", "药店", "大药房", "诊所", "体检", "口腔", "牙科", "医疗"], "medical"),
        (["学费", "培训", "课程", "教育", "书店", "网课", "驾校"], "education"),
        (["宠物", "猫粮", "狗粮"], "pets"),
        (["酒店", "宾馆", "民宿", "携程", "飞猪", "去哪儿", "同程", "景区", "门票", "旅游", "旅行"], "travel"),
        (["电影", "影城", "影院", "猫眼", "淘票票", "KTV", "游戏", "腾讯视频", "爱奇艺", "优酷", "网易云", "QQ音乐",
          "哔哩哔哩", "大麦", "Steam"], "entertainment"),
        (["宜家", "家居", "家具", "家电"], "household"),
        (["淘宝", "天猫", "京东", "拼多多", "抖音商城", "唯品会", "得物", "闲鱼", "当当"], "shopping"),
        (["红包", "礼物", "鲜花"], "socialGifts")
    ]

    /// 什么都卖的平台最常花在哪：页面上只写了平台名时，交给 AI 也看不出更多，就按这个记，标成猜的。
    static let platforms: [(name: String, key: String)] = [
        ("美团", "dining"),
        ("抖音", "shopping")
    ]

    /// 收入：（关键词，预置收入分类 key）。
    static let income: [(keywords: [String], key: String)] = [
        (["退款"], "refund"),
        (["工资", "薪资", "代发"], "salary"),
        (["奖金"], "bonus"),
        (["报销"], "reimbursement"),
        (["收益", "分红", "理财"], "investment"),
        (["红包", "转账"], "gifts")
    ]

    /// 商家是不是只写了平台名，是的话按平台最常花在哪猜一个支出分类。
    ///
    /// - Parameter merchant: 商家名。
    /// - Returns: 预置支出分类 key；不是这些平台时为 nil。
    static func platformKey(for merchant: String?) -> String? {
        guard let merchant else { return nil }
        return platforms.first { merchant.contains($0.name) }?.key
    }

    /// 按关键词找预置分类 key；依次看各段文字，先找到的为准。
    ///
    /// - Parameters:
    ///   - texts: 商家、商品说明、收款方全称等，按可信程度排列。
    ///   - isIncome: 是不是收入。
    /// - Returns: 预置分类 key；都对不上时为 nil。
    static func key(for texts: [String], isIncome: Bool) -> String? {
        let table = isIncome ? income : expense
        for text in texts where !text.isEmpty {
            for entry in table where entry.keywords.contains(where: { text.localizedCaseInsensitiveContains($0) }) {
                return entry.key
            }
        }
        return nil
    }
}
