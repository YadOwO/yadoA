import Foundation

/// App 自带的规则。
///
/// 改这里时把 `builtInVersion` 换成当时的时刻，再把同一份在 yado_console「截图识别」里发布，旧版 App 才跟着更新；
/// yado_ai 里也有一份（`screenshot/default-rules.ts`），没发布过时给管理端看，按 yado_ai `tools/screenshot-agent` 的说明重新生成。
nonisolated extension ScreenshotRules {
    /// 自带这份写于什么时候（Unix 秒）；服务端发布得更晚才用服务端的。
    static let builtInVersion = 1_798_547_049

    static let builtIn = ScreenshotRules(
        page: builtInPage,
        amount: AmountSize(minScale: 1.5, statusBarBottom: 0.06),
        direction: builtInDirection,
        labels: builtInLabels,
        merchant: builtInMerchant,
        wallet: builtInWallet,
        account: builtInAccount,
        category: builtInCategory
    )

    private static let builtInPage = PageWords(
        paid: [
            "支付成功", "付款成功", "交易成功", "转账成功", "收款成功", "退款成功", "支付完成", "付款完成", "交易完成",
            "已支付", "已收款", "已存入", "已退款", "确认收款", "账单详情", "交易详情",
            "支付时间", "付款时间", "交易时间", "付款方式", "支付方式", "交易方式", "收款方", "商户全称", "付款卡"
        ],
        failed: [
            "支付失败", "付款失败", "交易失败", "转账失败", "交易关闭", "已关闭", "已取消", "待支付", "待付款", "已撤销"
        ],
        // 提现、还款、充值是在自己的账户之间转，退款要找到原来那笔，几笔合在一起的要分开记
        unsupported: ["提现", "还款", "充值", "转入成功", "转出成功", "转出到", "退款", "合并支付", "合并付款", "亲属卡", "亲情卡", "代付"],
        ownTransferEndings: ["提现", "提现成功", "还款", "还款成功", "转入成功", "转出成功"]
    )

    private static let builtInDirection = DirectionWords(
        // 退款页上常常还写着原来的付款方式，所以有它就是收入，不再看付款字样
        refund: ["退款成功", "已退款", "退款到账"],
        // 「确认收款」「对方已收款」是付款人看到的，不算
        income: ["收款成功", "你已收款", "已存入"],
        // 收款方、商户这几栏也只有付款的人看得到
        expense: [
            "支付成功", "付款成功", "转账成功", "支付完成", "付款完成", "已支付", "实付",
            "付款方式", "支付方式", "付款卡", "扣款卡", "支付卡", "付款账户", "收款方", "收款人", "商户全称"
        ]
    )

    private static let builtInLabels = LabelNames(
        merchant: ["收款方", "收款人", "商户名称", "商家", "交易对方", "对方账户"],
        fullName: ["收款方全称", "商户全称"],
        payment: ["付款方式", "支付方式", "交易方式", "付款卡", "扣款卡", "支付卡", "付款账户"],
        time: ["支付时间", "付款时间", "交易时间", "转账时间", "创建时间", "收款时间", "到账时间", "退款时间"],
        item: ["商品说明", "商品名称", "商品", "转账说明", "转账备注", "付款说明"],
        category: ["账单分类", "交易分类"],
        amount: ["支付金额", "付款金额", "实付金额", "交易金额", "订单金额"]
    )

    private static let builtInMerchant = MerchantNames(
        skip: [
            "成功", "失败", "完成", "处理中", "等待", "详情", "已收款", "确认收款", "已存入", "退款", "回首页", "全部账单", "已支付"
        ],
        brands: ["luckin coffee"]
    )

    private static let builtInWallet = WalletColors(
        markers: ["支付成功", "付款成功", "转账成功", "支付完成", "付款完成"],
        // 转账页还没收款时标志是蓝色的钟，看颜色认不出，好在这两句只有微信写
        wechatWords: ["将退还给你", "提醒对方收款"],
        iconMarkers: ["已收款"],
        // 微信绿 #07C160；只有字和标志的笔画有颜色，占得不多。图片压缩后笔画边缘会变淡，所以纯度不要求全部
        wechatHue: [140, 158],
        wechatShare: 0.03,
        wechatPurity: 0.8,
        // 支付宝蓝 #1677FF；它是底色，字只占一小部分
        alipayHue: [208, 222],
        alipayShare: 0.6
    )

    private static let builtInAccount = AccountNames(
        // 「花呗」要排在「支付宝」前面，「微信分付」要排在「微信」前面
        wallets: [
            Group(key: "creditCard.huabei", keywords: ["花呗"]),
            Group(key: "creditCard.baitiao", keywords: ["白条"]),
            Group(key: "creditCard.douyinyuefu", keywords: ["抖音月付"]),
            Group(key: "creditCard.meituanyuefu", keywords: ["美团月付"]),
            Group(key: "creditCard.fenfu", keywords: ["分付"]),
            Group(key: "virtualAccount.wechat", keywords: ["零钱", "微信"]),
            Group(key: "virtualAccount.alipay", keywords: ["余额宝", "账户余额", "支付宝"])
        ],
        banks: [
            Group(key: "icbc", keywords: ["工商银行"]),
            Group(key: "ccb", keywords: ["建设银行"]),
            Group(key: "abc", keywords: ["农业银行"]),
            Group(key: "boc", keywords: ["中国银行"]),
            Group(key: "cmb", keywords: ["招商银行"]),
            Group(key: "bocom", keywords: ["交通银行"]),
            Group(key: "citic", keywords: ["中信银行"]),
            Group(key: "spdb", keywords: ["浦发银行", "浦东发展银行"]),
            Group(key: "ceb", keywords: ["光大银行"]),
            Group(key: "cgb", keywords: ["广发银行"])
        ]
    )

    private static let builtInCategory = CategoryWords(
        // 「美团」「抖音」这种什么都卖的平台不放进来，放在 platforms；纯数字的（「12306」「711」）也不放，商品说明里的订单号会碰上
        expense: [
            Group(key: "dining", keywords: [
                "美团外卖", "饿了么", "外卖", "餐饮", "餐厅", "餐馆", "饭店", "饭馆", "食堂", "早餐", "早点", "早茶", "夜宵", "小吃", "快餐", "火锅", "烧烤",
                "面馆", "米线", "米粉", "馄饨", "麻辣烫",
                "咖啡", "奶茶", "茶饮", "饮品", "甜品", "面包", "蛋糕", "烘焙", "汉堡", "披萨", "炸鸡",
                "星巴克", "Starbucks", "瑞幸", "luckin", "coffee", "库迪", "麦当劳", "肯德基", "KFC", "必胜客", "汉堡王",
                "德克士", "塔斯汀", "华莱士", "海底捞", "西贝",
                "喜茶", "奈雪", "蜜雪冰城", "茶百道", "古茗", "沪上阿姨", "霸王茶姬", "一点点", "CoCo", "书亦", "益禾堂"
            ]),
            Group(key: "automotive", keywords: [
                "加油", "中国石化", "中石化", "中国石油", "中石油", "壳牌", "停车", "洗车", "ETC", "充电桩", "特来电", "星星充电", "汽车"
            ]),
            Group(key: "transportation", keywords: [
                "滴滴", "打车", "出行", "地铁", "公交", "高德", "曹操", "T3出行", "花小猪", "铁路", "火车", "高铁", "航空", "机票",
                "哈啰", "青桔", "单车", "一嗨"
            ]),
            Group(key: "communication", keywords: ["话费", "流量", "宽带", "中国移动", "中国联通", "中国电信"]),
            Group(key: "housing", keywords: [
                "电费", "水费", "燃气", "物业", "房租", "租金", "国家电网", "南方电网", "自如", "贝壳", "电力", "生活缴费"
            ]),
            Group(key: "dailyNecessities", keywords: [
                "超市", "便利", "罗森", "全家", "7-Eleven", "美宜佳", "盒马", "永辉", "沃尔玛", "山姆", "大润发", "物美",
                "朴朴", "叮咚", "多多买菜", "美团优选", "生鲜", "水果", "菜市场", "日用"
            ]),
            Group(key: "clothing", keywords: [
                "优衣库", "UNIQLO", "ZARA", "H&M", "服饰", "服装", "男装", "女装", "鞋", "安踏", "李宁", "耐克", "Nike", "阿迪达斯"
            ]),
            Group(key: "medical", keywords: ["医院", "药房", "药店", "大药房", "诊所", "体检", "口腔", "牙科", "医疗"]),
            Group(key: "education", keywords: ["学费", "培训", "课程", "教育", "书店", "网课", "驾校"]),
            Group(key: "pets", keywords: ["宠物", "猫粮", "狗粮"]),
            Group(key: "travel", keywords: [
                "酒店", "宾馆", "民宿", "携程", "飞猪", "去哪儿", "同程", "景区", "门票", "旅游", "旅行"
            ]),
            Group(key: "entertainment", keywords: [
                "电影", "影城", "影院", "猫眼", "淘票票", "KTV", "游戏", "腾讯视频", "爱奇艺", "优酷", "网易云", "QQ音乐",
                "哔哩哔哩", "大麦", "Steam"
            ]),
            Group(key: "household", keywords: ["宜家", "家居", "家具", "家电"]),
            Group(key: "shopping", keywords: ["淘宝", "天猫", "京东", "拼多多", "抖音商城", "唯品会", "得物", "闲鱼", "当当"]),
            Group(key: "socialGifts", keywords: ["红包", "礼物", "鲜花"])
        ],
        // 页面上只写了平台名时，交给 AI 也看不出更多，就按这个记，标成猜的
        platforms: [
            Group(key: "dining", keywords: ["美团"]),
            Group(key: "shopping", keywords: ["抖音"])
        ],
        income: [
            Group(key: "refund", keywords: ["退款"]),
            Group(key: "salary", keywords: ["工资", "薪资", "代发"]),
            Group(key: "bonus", keywords: ["奖金"]),
            Group(key: "reimbursement", keywords: ["报销"]),
            Group(key: "investment", keywords: ["收益", "分红", "理财"]),
            Group(key: "gifts", keywords: ["红包", "转账"])
        ],
        vague: ["日用百货"]
    )
}
