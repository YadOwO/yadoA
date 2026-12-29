import Foundation

/// 别的记账 App 导出的表格里，一格文字属于哪种固定叫法。
///
/// 只收整格就是这个叫法、意思明确的；「还款」「充值」「提现」有人当真支出记，不收，留给 AI 看上下文判断。
/// 词表和 yado_ai 的 `modules/yadoa/bill-import/non-entry-labels.ts` 是同一份，改一边要改另一边。
nonisolated enum BillImportEntryLabel: Equatable, Sendable {
    /// 记下或改了账户余额（「初始金额」「更新余额」），在哪一列都不是收支。
    case balance
    /// 自己账户之间转钱（「转出」「转入」）；银行流水里可能是真收支，要看同一列还有什么。
    case accountMove
    /// 笼统的「转账」：和「支出」「收入」写在同一列时才肯定不是收支，当分类用时可能是转给别人的钱。
    case plainTransfer
    /// 「支出」。
    case expense
    /// 「收入」。
    case income

    /// 认一格文字：去掉全部空白、不分大小写，整格对上才算（「转出手续费」不算「转出」）。
    ///
    /// 整份文件每格都要过一遍，先用长度和开头挡掉长备注、金额和日期。
    static func of(_ text: String) -> BillImportEntryLabel? {
        guard let first = text.utf8.first, text.utf8.count <= maxLabelBytes else { return nil }
        // 数字、正负号、括号开头的是金额或日期
        guard !(0x21...0x40).contains(first) else { return nil }
        return labels[BillImportNormalize.compact(text).lowercased()]
    }

    /// 最长的叫法是带空格的英文，留出余量。
    private static let maxLabelBytes = 40

    /// 叫法 → 种类；键是去空白后的小写。
    private static let labels: [String: BillImportEntryLabel] = {
        let groups: [(BillImportEntryLabel, [String])] = [
            (.balance, [
                "初始金额", "初始余额", "期初金额", "期初余额", "新建卡片", "新建账户", "新增账户",
                "更新余额", "余额更新", "余额调整", "调整余额", "余额变更", "变更余额", "修改余额", "余额校正", "负债变更",
                "初始金額", "初始餘額", "期初金額", "期初餘額", "新建帳戶", "新增帳戶",
                "更新餘額", "餘額更新", "餘額調整", "調整餘額", "餘額變更", "變更餘額", "修改餘額", "餘額校正", "負債變更",
                "openingbalance", "startingbalance", "initialbalance", "initialamount",
                "balanceadjustment", "adjustbalance", "balanceupdate", "updatebalance",
            ]),
            (.accountMove, [
                "转出", "转入", "账户转出", "账户转入", "账户转账", "账户互转", "内部转账", "信用卡还款", "平账",
                "轉出", "轉入", "帳戶轉出", "帳戶轉入", "帳戶轉帳", "帳戶互轉", "內部轉帳", "信用卡還款", "平帳",
                "transferin", "transferout", "accounttransfer", "internaltransfer",
            ]),
            (.plainTransfer, ["转账", "转帐", "轉帳", "轉賬", "transfer", "transfers"]),
            (.expense, ["支出", "expense", "expenses"]),
            (.income, ["收入", "income"]),
        ]
        var result: [String: BillImportEntryLabel] = [:]
        for (label, names) in groups {
            for name in names { result[name] = label }
        }
        return result
    }()
}

/// 按固定叫法认出转账、余额调整的行，兜住对照表漏掉的。
///
/// AI 只看得到文件开头 30 行和取值不多的列，转账排在后面、分类又很多时它看不到「转出」「转入」，
/// 漏掉的会变成大额收支，还照原名新建分类（2026-12-28 用户反馈）。手机有整份文件，所以在这里再查一遍：
/// - 「初始金额」「更新余额」这类，在哪一列都跳过；
/// - 「转出」「转入」「转账」和「支出」「收入」写在同一列时跳过；
/// - 分类列里的「转出」「转入」，还有好几种别的分类时跳过。
nonisolated struct BillImportNonEntryRule: Sendable {
    /// 分类列里至少还有几种别的分类，才认「转出」「转入」是转账：只有这两种（加个手续费）的多半是银行流水，那是真收支。
    private static let minOtherCategories = 3

    /// 同时写着「支出」「收入」的列。
    private let kindColumns: Set<Int>

    /// 分类够多的分类列；分类不够多或没有分类列时为 nil。
    private let richCategoryColumn: Int?

    /// 先把数据行扫一遍，看清每一列是什么。
    ///
    /// - Parameters:
    ///   - rows: 表头以后的数据行。
    ///   - categoryColumn: 对照表里对方分类所在列。
    init(rows: ArraySlice<[String]>, categoryColumn: Int?) {
        var expenseColumns: Set<Int> = []
        var incomeColumns: Set<Int> = []
        var otherCategories: Set<String> = []
        for cells in rows {
            for (column, text) in cells.enumerated() where !text.isEmpty {
                switch BillImportEntryLabel.of(text) {
                case .expense:
                    expenseColumns.insert(column)
                case .income:
                    incomeColumns.insert(column)
                case .balance, .accountMove, .plainTransfer:
                    break
                case nil:
                    if column == categoryColumn, otherCategories.count < Self.minOtherCategories {
                        otherCategories.insert(BillImportNormalize.compact(text))
                    }
                }
            }
        }
        kindColumns = expenseColumns.intersection(incomeColumns)
        richCategoryColumn = otherCategories.count >= Self.minOtherCategories ? categoryColumn : nil
    }

    /// 这一行是不是转账或余额调整。
    func matches(_ cells: [String]) -> Bool {
        for (column, text) in cells.enumerated() {
            switch BillImportEntryLabel.of(text) {
            case .balance:
                return true
            case .accountMove:
                if kindColumns.contains(column) || column == richCategoryColumn { return true }
            case .plainTransfer:
                if kindColumns.contains(column) { return true }
            case .expense, .income, nil:
                break
            }
        }
        return false
    }
}
