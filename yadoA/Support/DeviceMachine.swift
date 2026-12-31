import Foundation

/// 当前设备的机型。
enum DeviceMachine {
    /// 机型标识，例如 `iPhone18,1`；模拟器上取它模拟的机型，而不是 Mac 的 `arm64`。
    static let identifier: String = {
        #if targetEnvironment(simulator)
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
            return simulated
        }
        #endif
        var systemInfo = utsname()
        uname(&systemInfo)
        return withUnsafeBytes(of: &systemInfo.machine) { buffer in
            String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
        }
    }()
}
