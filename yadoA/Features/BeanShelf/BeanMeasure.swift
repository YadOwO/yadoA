import Foundation

/// 豆子的大小看什么，用户在豆架右上角选。
///
/// 颗数永远是记账的天数，一天一颗，切换只改大小；豆架、点开一罐和分享图用同一个选择。
enum BeanMeasure: String, CaseIterable, Identifiable {
    /// 那天记了几笔。
    case count
    /// 那天花了多少。
    case expense
    /// 那天进账多少。
    case income
    /// 那天的收入减支出，为负的那几颗上色。
    case balance
    /// 同样是收入减支出，换成为正的那几颗上色。
    case surplus

    /// 在本机保存的选择。
    static let storageKey = "beanShelf.measure"

    /// 没选过时看支出。
    static let standard = BeanMeasure.expense

    var id: String { rawValue }

    /// 按钮上和读屏念的短名称；两种结余都叫「结余」。
    var titleKey: String {
        switch self {
        case .count: "bean.measure.count"
        case .expense: "bill.expense"
        case .income: "bill.income"
        case .balance, .surplus: "bill.balance"
        }
    }

    /// 菜单里的名称；两种结余写明给哪边上色。
    var menuTitleKey: String {
        switch self {
        case .count, .expense, .income: titleKey
        case .balance: "bean.measure.balance"
        case .surplus: "bean.measure.surplus"
        }
    }

    /// 是不是在看结余。
    var isBalance: Bool { self == .balance || self == .surplus }

    /// 是否把最大的一颗画成红豆。看结余时颜色只用来分正负，不再标红。
    var marksLargestInRed: Bool { !isBalance }

    /// 一个结余要不要上色、按哪边上色；不上色时为 `nil`。
    ///
    /// - Parameter value: `value(of:)` 给出的数。
    func tint(of value: Decimal) -> BillShareBean.Tint? {
        switch self {
        case .count, .expense, .income: nil
        case .balance: value < 0 ? .negative : nil
        case .surplus: value > 0 ? .positive : nil
        }
    }

    /// 一段时间的收支里要看的那个数；结余可能为负。
    ///
    /// - Parameter totals: 一天、一个月或一年的收支。
    func value(of totals: BillTotals) -> Decimal {
        switch self {
        case .count: Decimal(totals.transactionCount)
        case .expense: totals.expense
        case .income: totals.income
        case .balance, .surplus: totals.balance
        }
    }
}

/// 记过账的一天，对应罐子里的一颗豆。
struct BeanJarDay: Identifiable, Equatable {
    /// 哪一天 `YYYYMMDD`。
    let id: Int

    /// 这一天的收支。
    let totals: BillTotals

    /// 把按天汇总好的收支排成从早到晚的一列；豆架和月度报告都走这里，摆出来的才是同一堆豆子。
    ///
    /// - Parameter totalsByDay: 业务日到当天收支的映射。
    static func sorted(_ totalsByDay: [Int: BillTotals]) -> [BeanJarDay] {
        totalsByDay.map { BeanJarDay(id: $0.key, totals: $0.value) }.sorted { $0.id < $1.id }
    }

    /// 按某个维度看最突出的一天：数值（不管正负）最大，一样大时取日期晚的；全是零时为 `nil`。
    ///
    /// - Parameters:
    ///   - days: 一个月里记过账的日子。
    ///   - measure: 看什么。
    static func peak(in days: [BeanJarDay], by measure: BeanMeasure) -> BeanJarDay? {
        days.max {
            let lhs = abs(measure.value(of: $0.totals)), rhs = abs(measure.value(of: $1.totals))
            return lhs == rhs ? $0.id < $1.id : lhs < rhs
        }
        .flatMap { measure.value(of: $0.totals) == 0 ? nil : $0 }
    }
}

extension BeanJarPileRequest {
    /// 一个月的豆子：记过账的一天一颗，大小按选的维度。
    ///
    /// - Parameters:
    ///   - month: 哪个月，也是摆法的种子。
    ///   - days: 这个月记过账的日子，从早到晚。
    ///   - measure: 大小看什么。
    init(month: HomeMonth, days: [BeanJarDay], measure: BeanMeasure) {
        self.init(
            beans: days.map { day in
                let value = measure.value(of: day.totals)
                return BillShareBean(id: day.id, amount: abs(value).doubleValue, tint: measure.tint(of: value))
            },
            largestID: BeanJarDay.peak(in: days, by: measure)?.id,
            seed: UInt64(month.value)
        )
    }
}
