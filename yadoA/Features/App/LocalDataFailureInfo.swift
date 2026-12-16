import Foundation

/// 本地账本打不开时记下的错误编号来源，只保留 NSError 的域和错误码。
///
/// 阻断页要把编号显示给用户、写进求助邮件，所以这里刻意不存 `localizedDescription` 和 `userInfo` 里的任何字符串：
/// SwiftData / Core Data 的错误描述和 userInfo 常带账本文件的完整路径（含设备上的容器目录），
/// 不能出现在页面上或随邮件发出。域和错误码足够让开发者对照文档定位原因。
///
/// SwiftData 对真实的打开失败只报 `SD-1`，所以打开失败后还会只读探测一次账本（见 `LocalDataStoreProbe`），
/// 探测得到的域和错误码记在 `probe*` 字段里，剩余空间检查的结果记在 `diskSpace*` 字段里，一起拼进编号。
nonisolated struct LocalDataFailureInfo: Equatable, Sendable {
    /// 顶层错误的域，例如 `NSCocoaErrorDomain`。
    let domain: String

    /// 顶层错误的错误码，例如迁移失败的 134110。
    let code: Int

    /// 下层错误（`NSUnderlyingErrorKey`，没有时取 Core Data 放在 userInfo 里的 SQLite 结果码）的域；都没有时为 nil。
    let underlyingDomain: String?

    /// 下层错误的错误码；没有下层错误时为 nil。
    let underlyingCode: Int?

    /// 打开失败后只读探测账本得到的错误域；没有探测或探测成功时为 nil。
    let probeDomain: String?

    /// 只读探测得到的错误码；没有探测或探测成功时为 nil。
    let probeCode: Int?

    /// 探测错误的下层错误域（规则同 `underlyingDomain`）；没有时为 nil。
    let probeUnderlyingDomain: String?

    /// 探测错误的下层错误码；没有时为 nil。
    let probeUnderlyingCode: Int?

    /// 剩余空间检查发现空间不足时的错误域（`LocalDataStoreProbe.findingDomain`）；没有检查或空间足够时为 nil。
    let diskSpaceDomain: String?

    /// 剩余空间检查的错误码（`LocalDataStoreProbe.Finding.lowDiskSpace` 即 3）；没有检查或空间足够时为 nil。
    let diskSpaceCode: Int?

    /// 从任意错误提取域和错误码；下层错误只取一层。
    ///
    /// 如果是 `LocalDataOpenFailure`，主字段取原始打开错误，`probe*` 字段取只读探测的错误，
    /// `diskSpace*` 字段取剩余空间检查的错误（只取域和错误码，不取下层错误）；否则 `probe*` 和 `diskSpace*` 字段都为 nil。
    /// - Parameter error: 容器初始化抛出的错误。Swift 错误桥接成 NSError 后，域是类型名、错误码是枚举序号。
    init(error: Error) {
        let primaryError: Error
        let probeError: Error?
        let diskSpaceError: Error?
        if let openFailure = error as? LocalDataOpenFailure {
            primaryError = openFailure.openError
            probeError = openFailure.probeError
            diskSpaceError = openFailure.diskSpaceError
        } else {
            primaryError = error
            probeError = nil
            diskSpaceError = nil
        }

        let primary = Self.codes(of: primaryError)
        domain = primary.domain
        code = primary.code
        underlyingDomain = primary.underlying?.domain
        underlyingCode = primary.underlying?.code

        let probe = probeError.map(Self.codes(of:))
        probeDomain = probe?.domain
        probeCode = probe?.code
        probeUnderlyingDomain = probe?.underlying?.domain
        probeUnderlyingCode = probe?.underlying?.code

        let diskSpace = diskSpaceError.map { $0 as NSError }
        diskSpaceDomain = diskSpace?.domain
        diskSpaceCode = diskSpace?.code
    }

    /// 把错误桥接成 NSError，取出它的域和错误码，以及一层下层错误的域和错误码。
    ///
    /// 下层错误优先取 `NSUnderlyingErrorKey`；没有时取 userInfo 里 `NSSQLiteErrorDomain` 键的数字，
    /// Core Data 把 SQLite 结果码放在这里而不是作为下层错误。userInfo 里的字符串一律不读。
    /// - Parameter error: 要提取的错误。
    /// - Returns: 域、错误码和可选的下层域与错误码。
    private static func codes(
        of error: Error
    ) -> (domain: String, code: Int, underlying: (domain: String, code: Int)?) {
        let nsError = error as NSError
        let underlying: (domain: String, code: Int)?
        if let underlyingError = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            underlying = (underlyingError.domain, underlyingError.code)
        } else if let sqliteCode = nsError.userInfo[sqliteErrorUserInfoKey] as? NSNumber {
            underlying = (sqliteErrorUserInfoKey, sqliteCode.intValue)
        } else if let sqliteCode = nsError.userInfo[sqliteErrorUserInfoKey] as? Int {
            underlying = (sqliteErrorUserInfoKey, sqliteCode)
        } else {
            underlying = nil
        }
        return (nsError.domain, nsError.code, underlying)
    }

    /// Core Data 在 userInfo 里存放 SQLite 结果码用的键，同时也是 SQLite 错误的域名。
    private static let sqliteErrorUserInfoKey = "NSSQLiteErrorDomain"

    /// 给用户看、可拷贝的错误编号，由若干段 `<域缩写>-<code>` 用 `/` 连接。
    ///
    /// 段的顺序是：打开错误、它的下层错误、只读探测错误、探测的下层错误、剩余空间检查的错误；
    /// 没有的段跳过，重复的段只保留第一次出现的。例如：
    /// - `SD-1/Probe-1`：账本是旧格式版本，升级失败；
    /// - `SD-1/Probe-2`：认不出账本的格式；
    /// - `SD-1/Probe-3`：剩余空间不足；
    /// - `SD-1/NSCocoa-259/SQLite-26/Probe-3`：文件读不出，同时空间不足；
    /// - 模拟的迁移失败仍是 `NSCocoa-134110/NSCocoa-640`。
    var reference: String {
        let pairs: [(String?, Int?)] = [
            (domain, code),
            (underlyingDomain, underlyingCode),
            (probeDomain, probeCode),
            (probeUnderlyingDomain, probeUnderlyingCode),
            (diskSpaceDomain, diskSpaceCode),
        ]
        var segments: [String] = []
        for case let (segmentDomain?, segmentCode?) in pairs {
            let segment = "\(Self.abbreviation(forDomain: segmentDomain))-\(segmentCode)"
            if !segments.contains(segment) {
                segments.append(segment)
            }
        }
        return segments.joined(separator: "/")
    }

    /// 把错误域缩成编号里的短名。
    ///
    /// 常见的系统域和探测的自有域用固定缩写；其他域取最后一个 `.` 之后的部分，只留 ASCII 字母和数字、最多 16 个字符，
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
        case LocalDataStoreProbe.findingDomain:
            return "Probe"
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
