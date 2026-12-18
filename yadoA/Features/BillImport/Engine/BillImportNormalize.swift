import Foundation

/// 导入时比较文字用的几种归一化。
nonisolated enum BillImportNormalize {
    /// 去掉全部空白（含全角空格、制表符、换行）。
    ///
    /// 收/支列的取值按它整格精确匹配：「 支出 」和「支出」算同一个。
    static func compact(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { $0.properties.isWhitespace }) else { return text }
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars where !scalar.properties.isWhitespace {
            scalars.append(scalar)
        }
        return String(scalars)
    }

    /// 表头比较用：去空白、全角字母数字和标点换成半角（「金额（元）」→「金额(元)」、「收／支」→「收/支」），转小写。
    static func headerKey(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if scalar.properties.isWhitespace { continue }
            scalars.append(halfWidth(scalar))
        }
        return String(scalars).lowercased()
    }

    /// 查重比较备注用：转小写，去掉空白、标点和符号（「午饭 · 黄焖鸡」和「午饭·黄焖鸡」算同一个）。
    static func noteKey(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.lowercased().unicodeScalars {
            let properties = scalar.properties
            if properties.isWhitespace { continue }
            switch properties.generalCategory {
            case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation,
                 .initialPunctuation, .finalPunctuation, .otherPunctuation,
                 .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol,
                 .control, .format:
                continue
            default:
                scalars.append(halfWidth(scalar))
            }
        }
        return String(scalars)
    }

    /// 全角 ASCII（U+FF01…U+FF5E）换成半角，全角空格换成普通空格，其他原样。
    static func halfWidth(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
        switch scalar.value {
        case 0xFF01...0xFF5E:
            return Unicode.Scalar(scalar.value - 0xFEE0) ?? scalar
        case 0x3000:
            return " "
        default:
            return scalar
        }
    }

    /// 截到最多 `limit` 个字（按字符算，不切开表情和组合字）。
    static func truncated(_ text: String, to limit: Int) -> String {
        guard limit >= 0 else { return "" }
        guard text.count > limit else { return text }
        return String(text.prefix(limit))
    }

    /// 是不是表示「没有」的占位：空、「/」、「-」、「--」、「—」。
    static func isPlaceholder(_ text: String) -> Bool {
        switch text {
        case "", "/", "-", "--", "—", "／": true
        default: false
        }
    }
}
