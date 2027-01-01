import Foundation

/// 把一句话交上去之前，在手机上先遮掉账户名、余额、卡号和电话。
///
/// - 账户：机构自带的名称（「微信」「招商银行储蓄卡」）照写，AI 要靠它判断选对没有；用户自己起的名字换成「储蓄卡1」这样的叫法，
///   话里提到的也一起换。编号重新起，不用账本里的真实 ID；余额、卡号尾号不带。
/// - 文字：长数字（电话、卡号）、尾号、邮箱、网址遮掉；说到余额的句子，数字全部遮掉。
/// - AI 的回复和追问可能念出余额和别的流水，里面的数字一律遮掉。
struct AIFeedbackMasker {
    /// 把一个账户名换成什么。
    nonisolated struct Replacement: Codable, Equatable, Sendable {
        /// 账户原来的名称。
        let original: String

        /// 换成的叫法。
        let masked: String
    }

    /// 遮过的账户，顺序和发给 AI 的一样，只有启用的。
    let accounts: [AIFeedbackSample.Account]

    /// 真实账户 ID（UUID 字符串）到这一条里的编号。
    let aliases: [String: String]

    /// 要在文字里换掉的账户名，长的在前，免得短名字先把长名字拆开。
    let replacements: [Replacement]

    /// 遮掉的数字写成什么。
    private static let digitMask = "＊"

    /// 按发给 AI 的账户列表准备好怎么换。
    ///
    /// - Parameters:
    ///   - options: 这一句发给 AI 的账户；停用的不带。
    ///   - locale: 界面语言，账户类型的叫法按它取。
    init(options: [VoiceAccountOption], locale: Locale) {
        let standardNames = Self.standardNames(locale: locale)
        var accounts: [AIFeedbackSample.Account] = []
        var aliases: [String: String] = [:]
        var replacements: [Replacement] = []
        var usedNames: Set<String> = []
        for option in options where option.isActive {
            let baseName = Self.removingLastFourDigits(option.name)
            let isStandard = standardNames.contains(baseName)
            let stem = isStandard ? baseName : Self.typeName(option.type, locale: locale)
            let name = Self.unusedName(stem, isAlwaysNumbered: !isStandard, used: usedNames)
            usedNames.insert(name)
            let id = "a\(accounts.count + 1)"
            accounts.append(.init(id: id, name: name, type: option.type))
            aliases[option.id] = id
            // 一个字的名字不换：话里到处都可能碰上
            for original in Set([option.name, baseName]) where original != name && original.count > 1 {
                // 自带名称单独说出来可以照写：看不出指哪一张卡，不能改叫成第二张
                if isStandard && original == baseName { continue }
                replacements.append(Replacement(original: original, masked: name))
            }
        }
        self.accounts = accounts
        self.aliases = aliases
        self.replacements = replacements.sorted { $0.original.count > $1.original.count }
    }

    /// 用当时记下的换法再遮一次，例如用户后来改的备注。
    ///
    /// - Parameter replacements: 当时把哪些账户名换成了什么。
    init(replacements: [Replacement]) {
        accounts = []
        aliases = [:]
        self.replacements = replacements
    }

    /// 遮掉用户说的话、备注里的账户名、长数字、尾号和联系方式；说到余额时数字全部遮掉。
    ///
    /// - Parameter text: 原文。
    /// - Returns: 遮过的文字。
    func mask(_ text: String) -> String {
        var masked = maskingAccountNames(text)
        masked = masked.replacing(#/[\w.+\-]+@[\w\-]+(?:\.[\w\-]+)+/#, with: Self.digitMask)
        masked = masked.replacing(#/(?:https?://|www\.)\S+/#.ignoresCase(), with: Self.digitMask)
        if masked.contains(#/余额|餘額|还剩|還剩|剩余|剩餘|balance/#.ignoresCase()) {
            return Self.maskingDigits(masked)
        }
        masked = masked.replacing(#/(尾号|尾號|末四位|后四位|後四位|ending(?: in)?|last four)([^0-9]{0,4})[0-9]{2,4}/#.ignoresCase()) { match in
            "\(match.1)\(match.2)\(Self.digitMask)"
        }
        // 7 位以上连着的数字（中间允许空格和短横线，日期除外）：电话、卡号、单号。
        // 写 [0-9] 不写 \d：Swift 的 \d 连「一百」也算数字
        return masked.replacing(#/[0-9](?:[ \-]?[0-9]){6,}/#) { match in
            match.output.wholeMatch(of: #/[0-9]{4}-[0-9]{1,2}-[0-9]{1,2}/#) == nil ? Self.digitMask : String(match.output)
        }
    }

    /// 遮掉 AI 的回复和追问：账户名换掉，数字一律不留。
    ///
    /// - Parameter text: 原文。
    /// - Returns: 遮过的文字。
    func maskReply(_ text: String) -> String {
        Self.maskingDigits(maskingAccountNames(text))
    }

    /// 起一个没用过的叫法：自带名称第一张照写、第二张起带序号；用户自己起名的总带序号，看得出是换过的。
    ///
    /// - Parameters:
    ///   - stem: 名称主体。
    ///   - isAlwaysNumbered: 第一张是否也带序号。
    ///   - used: 已经用掉的叫法。
    private static func unusedName(_ stem: String, isAlwaysNumbered: Bool, used: Set<String>) -> String {
        if !isAlwaysNumbered, !used.contains(stem) { return stem }
        var index = isAlwaysNumbered ? 1 : 2
        while used.contains("\(stem)\(index)") { index += 1 }
        return "\(stem)\(index)"
    }

    /// 换掉文字里提到的账户名。
    ///
    /// 只在原文上从左到右扫一遍，每个位置取第一条对得上的规则（长的在前）；换出来的文字不再扫描，
    /// 免得后一条规则又改了前一条换好的名字，把一个账户说成另一个。
    private func maskingAccountNames(_ text: String) -> String {
        guard !replacements.isEmpty else { return text }
        var result = ""
        var index = text.startIndex
        while index < text.endIndex {
            let rest = text[index...]
            if let match = replacements.first(where: { !$0.original.isEmpty && rest.hasPrefix($0.original) }) {
                result += match.masked
                index = text.index(index, offsetBy: match.original.count, limitedBy: text.endIndex) ?? text.endIndex
            } else {
                result.append(text[index])
                index = text.index(after: index)
            }
        }
        return result
    }

    /// 遮掉全部数字，小数、千分位连在一起算一个。
    private static func maskingDigits(_ text: String) -> String {
        text.replacing(#/[0-9][0-9.,]*/#, with: digitMask)
    }

    /// 去掉同名账户后面带的卡号尾号：「招商银行储蓄卡（1234）」→「招商银行储蓄卡」。
    private static func removingLastFourDigits(_ name: String) -> String {
        name.replacing(#/\s*[（(][0-9]{1,4}[）)]$/#, with: "")
    }

    /// App 自带的账户名称：各家机构的、带卡种的、账户分类的，和「不关联账户」；这些不是用户起的，可以照写。
    private static func standardNames(locale: Locale) -> Set<String> {
        var names = Set(AccountCategory.allCases.map { $0.title(locale: locale) })
        names.insert(AccountLocalization.string("account.unlinked.name", locale: locale))
        for template in AccountTemplate.all {
            let name = template.name(locale: locale)
            names.insert(name)
            names.insert(Account.displayName(
                accountType: template.accountType, templateID: template.id, name: name, locale: locale
            ))
        }
        return names
    }

    /// 账户类型的叫法；不认识的类型写成「账户」。
    private static func typeName(_ rawValue: String, locale: Locale) -> String {
        AccountType(rawValue: rawValue)?.title(locale: locale)
            ?? AccountLocalization.string("ai.feedback.account.unnamed", locale: locale)
    }
}
