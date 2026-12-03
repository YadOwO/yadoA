import StoreKit

/// 当前这个包是怎么装上的：TestFlight、App Store，还是 Xcode 直接装的开发包。
///
/// TestFlight 和上架是同一个 Release 包，编译时分不出来，只能运行时问 StoreKit：
/// `AppTransaction` 的环境在 TestFlight 包里是 `.sandbox`，App Store 包是 `.production`，Xcode 装的是 `.xcode`。
/// 启动后读一次（`load()`），读到之前或读不到（离线、StoreKit 出错）时一律按 App Store 包处理，宁可少显示测试用的内容。
enum AppDistribution {
    /// 是否为 TestFlight 包；`load()` 读到结果之前为 false。
    private(set) static var isTestFlight = false

    /// 问 StoreKit 当前包的分发环境并记下来；读不到时保持原值。
    ///
    /// 只在允许联网后调用：第一次读可能要向 App Store 取数据，中国大陆用户同意隐私政策之前不发。
    static func load() async {
        guard let result = try? await AppTransaction.shared else { return }
        // 只用来决定显示不显示测试用的耗时，验签没通过的也照样采用
        let transaction: AppTransaction = switch result {
        case let .verified(transaction), let .unverified(transaction, _): transaction
        }
        isTestFlight = transaction.environment == .sandbox
    }
}
