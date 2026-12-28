import Foundation
import Observation
import Security

/// 截图记账的免费试用：不是会员的，每台设备能先免费记成 10 张，用完才要开会员。
///
/// - 记成一张才算一次：没认出来、记过的截图、改成打开 App 手动记的都不算；会员记的也不算。
/// - 两种识别方式共用这 10 次。只免会员，不免点数：AI 识别照常登录、扣 AI 点数。
/// - 次数只记在这台设备的钥匙串里，不上传、不跟账号走；删掉 App 重装也还在，免得重装一次又有 10 次。
@Observable
final class ScreenshotFreeTrial {
    /// 每台设备能免费记成几张。
    static let limit = 10

    /// App 里唯一的一份：后台截图记账和设置页用的是同一份，记完设置页的数字跟着变。
    static let shared = ScreenshotFreeTrial(storage: .keychain)

    /// 已经用掉几次。
    private(set) var usedCount = 0

    /// 存次数的地方。
    @ObservationIgnored private let storage: Storage

    /// - Parameter storage: 存次数的地方；测试时注入内存里的。
    init(storage: Storage) {
        self.storage = storage
        refresh()
    }

    /// 还剩几次。
    var remaining: Int {
        max(0, Self.limit - usedCount)
    }

    /// 是否一次都没用过。
    var isUntouched: Bool {
        usedCount == 0
    }

    /// 重新读一次存着的次数；读不出来（钥匙串暂时不可用）时保留手上的数字。
    func refresh() {
        guard let stored = storage.load() else { return }
        usedCount = max(0, stored)
    }

    /// 记成了一张，用掉一次。
    ///
    /// 先重新读再加一；读不出来时只改手上的数字、不写回去，免得用旧数字盖掉存着的。
    func consume() {
        guard let stored = storage.load() else {
            usedCount += 1
            return
        }
        usedCount = max(0, stored) + 1
        storage.save(usedCount)
    }

    #if DEBUG
    /// 「开发」页用：恢复成一次都没用过。钥匙串里的次数卸载重装也不会清，只能从这里重置。
    func resetForTesting() {
        usedCount = 0
        storage.save(0)
    }
    #endif

    /// 存次数的地方：读出来、写回去。
    struct Storage {
        /// 读出已经用掉几次：没存过时为 0，读取出错时为 nil。
        let load: () -> Int?

        /// 存下已经用掉几次。
        let save: (Int) -> Void
    }
}

extension ScreenshotFreeTrial.Storage {
    /// 存在这台设备的钥匙串里：首次解锁后可读，不进 iCloud 钥匙串，也不随备份换到别的设备。
    static var keychain: Self {
        let identity: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "\(Bundle.main.bundleIdentifier ?? "yadoA").screenshot-free-trial",
            kSecAttrAccount as String: "used-count"
        ]
        return Self(
            load: {
                var query = identity
                query[kSecReturnData as String] = true
                query[kSecMatchLimit as String] = kSecMatchLimitOne
                var result: CFTypeRef?
                switch SecItemCopyMatching(query as CFDictionary, &result) {
                case errSecSuccess:
                    guard let data = result as? Data, let value = String(data: data, encoding: .utf8) else { return nil }
                    return Int(value)
                case errSecItemNotFound:
                    return 0
                default:
                    return nil
                }
            },
            save: { count in
                let data = Data(String(count).utf8)
                let changes = [kSecValueData as String: data] as CFDictionary
                guard SecItemUpdate(identity as CFDictionary, changes) == errSecItemNotFound else { return }
                var attributes = identity
                attributes[kSecValueData as String] = data
                attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
                SecItemAdd(attributes as CFDictionary, nil)
            }
        )
    }
}
