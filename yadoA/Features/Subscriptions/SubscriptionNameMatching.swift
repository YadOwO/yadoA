import Foundation

/// 订阅名的归一化：和 yado_ai 的 `matching.ts`（`toCoreName`、`squash`、`toAliasKey`）一一对应。
///
/// 图标库名单里的叫法是服务端按同样规则算好的键（小写、去掉末尾的套餐说法、空格和符号），
/// 本机把用户打的名字按同一规则算成键再去比，「ChatGPT Plus」「Chat GPT」「chatgpt」都是 `chatgpt`。
/// 两边规则不一致只会少认出几个名字，不会认错；改规则时两边一起改，并同步更新测试里的对照用例。
nonisolated enum SubscriptionNameMatching {
    /// 键至少要有几个字符：一个字母（「X」）太容易认错。
    static let minKeyLength = 2

    /// 名称末尾常见的套餐、档位、计费说法（已是小写），和服务端的 `PLAN_SUFFIXES` 相同，长的在前。
    ///
    /// 英文按整词去掉（「keep pro」去掉 pro，「netflixpro」不动）；中日韩文直接去掉末尾。
    static let planSuffixes: [String] = [
        // 英文
        "plus", "pro", "premium", "vip", "svip", "max", "ultra", "family", "individual", "student", "basic",
        "standard", "membership", "member", "subscription", "annual", "yearly", "monthly", "plan",
        // 简体、繁体中文
        "连续包月", "連續包月", "连续包年", "連續包年", "超级会员", "超級會員", "大会员", "大會員", "会员", "會員",
        "黄金", "黃金", "白金", "铂金", "鉑金", "钻石", "鑽石", "黑胶", "黑膠", "年费", "年費", "月费", "月費",
        "包月", "包年", "年卡", "月卡", "季卡", "订阅", "訂閱", "家庭版", "个人版", "個人版", "家庭", "学生",
        "學生", "套餐",
        // 日文、韩文
        "プレミアム", "プラン", "会員", "프리미엄", "멤버십",
    ].sorted { $0.count > $1.count }

    /// 名称末尾要一起去掉的空白和连接符号，和服务端的 `TRAILING_SEPARATORS_PATTERN` 相同。
    private static let trailingSeparators: Set<Character> = ["-", "–", "—", "·", "・", "|", ":", ",", "、", "/", "+"]

    /// 括号开头，NFKC 已把全角圆括号转成半角。
    private static let openingBrackets: Set<Character> = ["(", "[", "【"]

    /// 括号结尾。
    private static let closingBrackets: Set<Character> = [")", "]", "】"]

    // MARK: - 和服务端对应的规则

    /// 去掉所有空格和符号，只留小写字母和数字（`squash`）。
    ///
    /// - Parameter text: 原文。
    /// - Returns: 只含小写字母数字的文字。
    static func squash(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.precomposedStringWithCompatibilityMapping.lowercased().unicodeScalars
        where isLetterOrNumber(scalar) {
            scalars.append(scalar)
        }
        return String(scalars)
    }

    /// 从订阅名里取出服务本名：去掉括号内容、加号和末尾的套餐说法（`toCoreName`）。
    ///
    /// 去完为空时保留去之前的样子（名字本身就是「会员」时不去掉）。
    ///
    /// - Parameter name: 订阅名。
    /// - Returns: 小写的服务本名，单个空格分隔。
    static func coreName(_ name: String) -> String {
        var text = removingBrackets(name.precomposedStringWithCompatibilityMapping.lowercased())
        text = collapsingWhitespace(text.replacingOccurrences(of: "+", with: " "))

        var isChanged = true
        while isChanged {
            isChanged = false
            text = droppingTrailingSeparators(text)
            for suffix in planSuffixes {
                guard text.hasSuffix(suffix), text.count > suffix.count else { continue }
                let before = String(text.dropLast(suffix.count))
                // 英文后缀要是完整的词：前面还连着英文字母或数字时不去
                if isASCIIWord(suffix), let last = before.last, isASCIIAlphanumeric(last) { continue }
                let trimmed = droppingTrailingSeparators(before)
                guard !squash(trimmed).isEmpty else { continue }
                text = trimmed
                isChanged = true
                break
            }
        }
        return collapsingWhitespace(text)
    }

    /// 图标库里叫法的键（`toAliasKey`）：服务本名去掉所有空格和符号。
    ///
    /// - Parameter name: 订阅名。
    /// - Returns: 只含小写字母数字的键；短于 `minKeyLength` 时不能用来比对。
    static func aliasKey(_ name: String) -> String {
        squash(coreName(name))
    }

    // MARK: - 改成正式名称

    /// 把订阅名拆成服务本名和末尾的套餐说法，套餐说法保留用户的原样（大小写、空格）。
    ///
    /// 只拆末尾：末尾的符号、括号和套餐说法归到后半段，例如「gpt plus」→「gpt」+「 plus」，
    /// 「B站大会员」→「B站」+「大会员」。用来把服务本名换成正式名称、套餐说法照旧。
    ///
    /// - Parameter name: 订阅名。
    /// - Returns: 本名和后半段；本名为空或拆不出时后半段为空。
    static func splitPlan(_ name: String) -> (core: String, tail: String) {
        let original = Array(name.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCompatibilityMapping)
        let lower = original.map { Self.lowercased($0) }
        var end = original.count

        var isChanged = true
        while isChanged {
            isChanged = false
            while end > 0, isTrailingSeparator(lower[end - 1]) {
                end -= 1
            }
            // 末尾一对括号：前面还有本名时整段归到后半段
            if end > 0, closingBrackets.contains(lower[end - 1]),
               let opening = lower[..<(end - 1)].lastIndex(where: { openingBrackets.contains($0) || closingBrackets.contains($0) }),
               openingBrackets.contains(lower[opening]),
               !squash(String(original[..<opening])).isEmpty {
                end = opening
                isChanged = true
                continue
            }
            for suffix in planSuffixes {
                let characters = Array(suffix)
                guard end > characters.count, Array(lower[(end - characters.count)..<end]) == characters else { continue }
                let start = end - characters.count
                if isASCIIWord(suffix), isASCIIAlphanumeric(lower[start - 1]) { continue }
                guard !squash(String(original[..<start])).isEmpty else { continue }
                end = start
                isChanged = true
                break
            }
        }
        // 本名末尾的空白、符号归到后半段
        while end > 0, isTrailingSeparator(lower[end - 1]) {
            end -= 1
        }
        return (String(original[..<end]), String(original[end...]))
    }

    /// 正式名称接上用户原来的套餐说法：「ChatGPT」+「 Plus」→「ChatGPT Plus」。
    ///
    /// 正式名称以英文结尾、套餐说法以英文开头又没隔开时补一个空格（「网飞VIP」→「Netflix VIP」）。
    ///
    /// - Parameters:
    ///   - officialName: 服务的正式名称。
    ///   - tail: `splitPlan` 拆出的后半段。
    /// - Returns: 换好的订阅名。
    static func renamed(officialName: String, tail: String) -> String {
        guard let last = officialName.last, let first = tail.first,
              isASCIIAlphanumeric(lowercased(last)),
              isASCIIAlphanumeric(lowercased(first)) else {
            return officialName + tail
        }
        return officialName + " " + tail
    }

    // MARK: - 小工具

    /// Unicode 的字母或数字（对应正则的 `\p{L}\p{N}`）。
    private static func isLetterOrNumber(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .decimalNumber, .letterNumber, .otherNumber:
            true
        default:
            false
        }
    }

    /// 一个字符的小写；小写后变成几个字符的（极少见）保持原样，拆名字时位置才对得上。
    private static func lowercased(_ character: Character) -> Character {
        let lowered = String(character).lowercased()
        return lowered.count == 1 ? Character(lowered) : character
    }

    /// 只含小写英文字母和数字。
    private static func isASCIIWord(_ text: String) -> Bool {
        !text.isEmpty && text.allSatisfy(isASCIIAlphanumeric)
    }

    /// 小写英文字母或数字。
    private static func isASCIIAlphanumeric(_ character: Character) -> Bool {
        guard character.isASCII, let ascii = character.asciiValue else { return false }
        return (ascii >= 0x61 && ascii <= 0x7A) || (ascii >= 0x30 && ascii <= 0x39)
    }

    /// 末尾要去掉的空白或连接符号。
    private static func isTrailingSeparator(_ character: Character) -> Bool {
        character.isWhitespace || trailingSeparators.contains(character)
    }

    /// 去掉末尾的空白和连接符号。
    private static func droppingTrailingSeparators(_ text: String) -> String {
        var result = text
        while let last = result.last, isTrailingSeparator(last) {
            result.removeLast()
        }
        return result
    }

    /// 连续空白合成一个空格，去掉首尾空白。
    private static func collapsingWhitespace(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// 括号连同里面的内容换成一个空格（「Spotify (家庭)」「【年付】」），和服务端的 `BRACKETED_PATTERN` 相同：
    /// 开括号到下一个括号字符之间，如果那个字符是闭括号就算一对。
    private static func removingBrackets(_ text: String) -> String {
        let characters = Array(text)
        var result = ""
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if openingBrackets.contains(character),
               let next = characters[(index + 1)...].firstIndex(where: { openingBrackets.contains($0) || closingBrackets.contains($0) }),
               closingBrackets.contains(characters[next]) {
                result.append(" ")
                index = next + 1
                continue
            }
            result.append(character)
            index += 1
        }
        return result
    }
}
