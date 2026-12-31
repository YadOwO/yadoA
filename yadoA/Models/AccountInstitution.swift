import Foundation

/// 服务端下发的一家银行或钱包，字段照 yado_ai `GET /v1/yadoa/account-institutions` 的响应。
nonisolated struct AccountInstitution: Codable, Hashable, Sendable {
    /// 各界面语言下的名称。
    nonisolated struct Names: Codable, Hashable, Sendable {
        /// 简体中文。
        var simplified: String

        /// 繁体中文。
        var traditional: String

        /// 英文。
        var english: String

        private enum CodingKeys: String, CodingKey {
            case simplified = "zh-Hans"
            case traditional = "zh-Hant"
            case english = "en"
        }
    }

    /// 机构代码；账户存的模板编号是「类型.代码」，例如 `debitCard.icbc`。
    var code: String

    /// 哪几种账户能选它，值是 `AccountType.rawValue`；可能有这一版不认识的。
    var types: [String]

    /// 是不是银行：银行的账户名带上卡种。
    var isBank: Bool

    /// 各界面语言下的名称。
    var names: Names

    /// 截图里的付款方式包含其中一个就认作这家；截图识别规则里已经有的银行是空的。
    var keywords: [String]

    /// logo 的文件名，内容变了文件名跟着变；没有时为 nil，用 App 自带的或通用图标。
    var logo: String?

    /// 能不能用：代码要拼进模板编号，logo 文件名要拼进路径，格式不对的整家不要。
    var isValid: Bool {
        code.wholeMatch(of: #/[a-z0-9]{2,20}/#) != nil
            && code != "other"
            && [names.simplified, names.traditional, names.english].allSatisfy { !$0.isEmpty }
            && (logo.map { $0.wholeMatch(of: #/[a-z0-9]+-[0-9a-f]+\.png/#) != nil } ?? true)
    }
}

/// 服务端下发的整份名单：全部机构，加上各地区列出哪些。存在本机时也用这个格式。
nonisolated struct AccountInstitutionList: Codable, Equatable, Sendable {
    /// 一个地区列出的机构代码，都按显示顺序；每一类末尾的「其他」由 App 补。
    nonisolated struct Lineup: Codable, Equatable, Sendable {
        /// 两位大写地区代码；没单独定列表的地区共用的那份为 nil。
        var region: String?

        /// 钱包。
        var wallets: [String]

        /// 储蓄卡能选的银行。
        var banks: [String]

        /// 信用账户能选的机构。
        var credits: [String]
    }

    /// 全部机构，不分地区；没有地区列出的也在，已经建好的账户要用。
    var institutions: [AccountInstitution]

    /// 单独定了列表的地区，顺序就是「其他国家和地区」页的顺序。
    var lineups: [Lineup]

    /// 没单独定列表的地区用的。
    var defaultLineup: Lineup

    init(institutions: [AccountInstitution], lineups: [Lineup], defaultLineup: Lineup) {
        self.institutions = institutions
        self.lineups = lineups
        self.defaultLineup = defaultLineup
    }

    /// 认不出、格式不对的那一家跳过，不让一家写错就整份作废。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        institutions = try container.decode([LossyInstitution].self, forKey: .institutions)
            .compactMap(\.value)
            .filter(\.isValid)
        lineups = try container.decode([Lineup].self, forKey: .lineups)
        defaultLineup = try container.decode(Lineup.self, forKey: .defaultLineup)
    }

    /// 有没有内容；空的多半是服务端出了问题，不能拿来换掉手上的。
    var isUsable: Bool {
        !institutions.isEmpty && !lineups.isEmpty
    }

    private enum CodingKeys: String, CodingKey {
        case institutions, lineups, defaultLineup
    }

    /// 读不出来时留空的一家。
    private nonisolated struct LossyInstitution: Decodable {
        let value: AccountInstitution?

        init(from decoder: Decoder) throws {
            value = try? AccountInstitution(from: decoder)
        }
    }
}
