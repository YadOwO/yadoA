import Foundation
import OSLog
import Security

/// Logto SDK 存在钥匙串里的 refresh token。
///
/// SDK 读写钥匙串失败时不报错：没存上，下次启动就会拿旧的去换，登录随之作废；没读出来，又会当成没登录。
/// 这里只核对和补存，平时的读写仍由 SDK 做。
nonisolated enum StoredRefreshToken {
    /// 读钥匙串的结果。
    enum Reading: Equatable {
        /// 读到了。
        case found(String)

        /// 钥匙串里没有这一条。
        case missing

        /// 有没有不知道：钥匙串暂时打不开（例如手机重启后还没解锁过）。
        case unreadable
    }

    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "yadoA", category: "StoredRefreshToken")

    /// SDK 存 refresh token 用的那一条；名字取自 SDK 1.2.0 的 `LogtoClient+PersistStorage.swift`，升级 SDK 时要核对。
    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "io.logto.client",
            kSecAttrAccount as String: "refresh_token"
        ]
    }

    /// 读钥匙串里现在存着的 refresh token。
    static func read() -> Reading {
        var query = query
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        switch SecItemCopyMatching(query as CFDictionary, &result) {
        case errSecSuccess:
            guard let data = result as? Data else { return .unreadable }
            return .found(String(decoding: data, as: UTF8.self))
        case errSecItemNotFound:
            return .missing
        default:
            return .unreadable
        }
    }

    /// 核对刚换到的 refresh token 存上了没有，没存上就补存一次。
    ///
    /// 只改已有的那一条，不新建：退出登录后不会留下 SDK 清不掉的凭证。
    ///
    /// - Parameter token: SDK 内存里最新的 refresh token。
    static func ensureSaved(_ token: String?) {
        guard let token, read() != .found(token) else { return }
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: Data(token.utf8)] as CFDictionary)
        if status != errSecSuccess {
            logger.error("refresh token not saved, status \(status, privacy: .public)")
        }
    }
}
