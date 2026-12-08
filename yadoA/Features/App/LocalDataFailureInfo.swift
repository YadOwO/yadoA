import Foundation

/// 本地账本打不开时记下的错误编号来源，只保留 NSError 的域和错误码。
///
/// 阻断页要把编号显示给用户、写进求助邮件，所以这里刻意不存 `localizedDescription` 和 `userInfo` 里的任何字符串：
/// SwiftData / Core Data 的错误描述和 userInfo 常带账本文件的完整路径（含设备上的容器目录），
/// 不能出现在页面上或随邮件发出。域和错误码足够让开发者对照文档定位原因。
nonisolated struct LocalDataFailureInfo: Equatable, Sendable {
    /// 顶层错误的域，例如 `NSCocoaErrorDomain`。
    let domain: String

    /// 顶层错误的错误码，例如迁移失败的 134110。
    let code: Int

    /// 下层错误（`NSUnderlyingErrorKey`）的域；没有下层错误时为 nil。
    let underlyingDomain: String?

    /// 下层错误的错误码；没有下层错误时为 nil。
    let underlyingCode: Int?

    /// 从任意错误提取域和错误码；下层错误只取一层。
    ///
    /// - Parameter error: 容器初始化抛出的错误。Swift 错误桥接成 NSError 后，域是类型名、错误码是枚举序号。
    init(error: Error) {
        let nsError = error as NSError
        domain = nsError.domain
        code = nsError.code
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            underlyingDomain = underlying.domain
            underlyingCode = underlying.code
        } else {
            underlyingDomain = nil
            underlyingCode = nil
        }
    }

    /// 给用户看、可拷贝的错误编号，格式为 `<域缩写>-<code>`，有下层错误时再接 `/<域缩写>-<code>`。
    ///
    /// 例如迁移时磁盘空间不足是 `NSCocoa-134110/NSCocoa-640`。
    var reference: String {
        var text = "\(Self.abbreviation(forDomain: domain))-\(code)"
        if let underlyingDomain, let underlyingCode {
            text += "/\(Self.abbreviation(forDomain: underlyingDomain))-\(underlyingCode)"
        }
        return text
    }

    /// 把错误域缩成编号里的短名。
    ///
    /// 常见的系统域用固定缩写；其他域取最后一个 `.` 之后的部分，只留 ASCII 字母和数字、最多 16 个字符，
    /// 保证编号里不会混进路径或其他特殊字符。取不到时为 `Unknown`。
    /// - Parameter domain: NSError 的域。
    /// - Returns: 编号里使用的域缩写。
    static func abbreviation(forDomain domain: String) -> String {
        switch domain {
        case NSCocoaErrorDomain:
            return "NSCocoa"
        case "NSSQLiteErrorDomain":
            return "SQLite"
        case NSPOSIXErrorDomain:
            return "POSIX"
        case NSOSStatusErrorDomain:
            return "OSStatus"
        default:
            break
        }
        if domain.contains("SwiftData") {
            return "SD"
        }
        let lastComponent = domain.split(separator: ".").last.map(String.init) ?? ""
        var result = ""
        result.unicodeScalars.append(
            contentsOf: lastComponent.unicodeScalars
                .filter { $0.isASCII && CharacterSet.alphanumerics.contains($0) }
                .prefix(16)
        )
        return result.isEmpty ? "Unknown" : result
    }
}
