import SwiftUI
import UIKit

/// 新建账户时能选的银行、钱包：从 yado_ai 取名单、各地区的排列和 logo，App 自带的一份在没取到时兜底。
///
/// - App 打开、回到前台时取一次（一小时内取过的不再取），整份下载，不带账号，也不上传任何内容；取不到时用上次的。
/// - logo 和 App 自带的一样时用自带的，不下载，见 `AccountBundledLogos`。
/// - 名单和 logo 存在 Application Support，不会被系统清掉：断网时老账户照样显示名称和图标。
/// - 机构只加不减：服务端这次没给、以前给过的，不再列出来，建好的账户照常显示。
/// - 自带的名单里没有、下发的又还没下载到时（刚换手机），这类账户显示存下的名称和通用图标，下载到以后自己换上。
/// - 内容是公开的、和用户无关，清除本地数据时不用删。
@Observable
final class AccountInstitutionCatalog {
    /// 名单的接口路径，logo 在它下面的 `logos/`。
    static let path = "v1/yadoa/account-institutions"

    /// 隔多久才再取一次；开发版每次都取。
    #if ENV_DEV
    static let refreshInterval: TimeInterval = 0
    #else
    static let refreshInterval: TimeInterval = 60 * 60
    #endif

    /// 全 App 共用的一份。跑测试和 UI 自动化时是空的、也不去取，画面和断言不受下载过的内容影响。
    static let shared = AccountInstitutionCatalog(directory: isDisabled ? nil : defaultDirectory)

    /// 存名单和 logo 的目录。
    private static let defaultDirectory = URL.applicationSupportDirectory
        .appending(path: "AccountInstitutions", directoryHint: .isDirectory)

    /// 是否只用自带的名单。
    private static var isDisabled: Bool {
        #if DEBUG
        AppRegion.isRunningTests
        #else
        false
        #endif
    }

    /// 正在用的名单，机构里含以前给过、现在不再列的；从没取到过时为 nil，都用自带的。
    private(set) var list: AccountInstitutionList?

    /// 由机构得出的账户模板。
    private(set) var templates: [AccountTemplate] = []

    /// 模板编号到模板的索引，账户列表每一行都要查。
    private var templatesByID: [String: AccountTemplate] = [:]

    /// 下载好的 logo，按文件名存。
    private var logos: [String: UIImage] = [:]

    /// 存名单和 logo 的目录；为 nil 时只放在内存里。
    @ObservationIgnored private let directory: URL?

    /// 上次取全的时刻，只记在内存里：App 重新启动就再取一次。
    @ObservationIgnored private var fetchedAt: Date?

    /// 是否正在取。
    @ObservationIgnored private var isRefreshing = false

    /// 创建名单并读出本机存的那份。
    ///
    /// - Parameter directory: 存名单和 logo 的目录；为 nil 时不读也不存，测试可注入临时目录。
    init(directory: URL?) {
        self.directory = directory
        guard let listURL, let data = try? Data(contentsOf: listURL),
              let stored = try? JSONDecoder().decode(AccountInstitutionList.self, from: data), stored.isUsable
        else { return }
        for file in Self.downloadedLogos(in: stored) {
            logos[file] = logoURL(file).flatMap { UIImage(contentsOfFile: $0.path(percentEncoded: false)) }
        }
        use(stored)
    }

    // MARK: - 查

    /// 按编号查模板；不认识的为 nil。
    func template(id: String) -> AccountTemplate? {
        templatesByID[id]
    }

    /// 某个地区列出哪些机构；没单独定列表的地区用共用的那份。从没取到过名单时为 nil。
    ///
    /// - Parameter region: 两位大写地区代码；取不到地区时为 nil。
    func lineup(region: String?) -> AccountTemplateLineup? {
        guard let list else { return nil }
        let lineup = region.flatMap { region in list.lineups.first { $0.region == region } } ?? list.defaultLineup
        return AccountTemplateLineup(walletCodes: lineup.wallets, bankCodes: lineup.banks, creditCodes: lineup.credits)
    }

    /// 单独定了列表的地区，按显示顺序；从没取到过名单时为 nil。
    var regionCodes: [String]? {
        list?.lineups.compactMap(\.region)
    }

    /// 截图里写着哪些字样时能照着建哪种卡：key 是模板编号，例如 `debitCard.psbc`；识别规则里已经有的银行不在这里。
    var screenshotCards: [ScreenshotRules.Group] {
        templates.compactMap { template in
            guard template.accountType.showsInstitution, let keywords = template.institution?.keywords, !keywords.isEmpty
            else { return nil }
            return ScreenshotRules.Group(key: template.id, keywords: keywords)
        }
    }

    /// 机构的标志：有下载好的 logo 用它，否则用 App 自带的图；都没有时为 nil，由调用方显示通用图标。
    ///
    /// - Parameters:
    ///   - brandImageName: Asset Catalog 里的图片名。
    ///   - logoFile: 要下载的 logo 文件名。
    func brandImage(named brandImageName: String?, logoFile: String?) -> Image? {
        if let image = logoFile.flatMap({ logos[$0] }) { return Image(uiImage: image) }
        return brandImageName.map { Image($0) }
    }

    // MARK: - 取

    /// 取一次最新的名单，把自带的里没有的 logo 下载好再换上；取不到时保留手上这份，不提示。
    ///
    /// 调用前要先确认允许联网。logo 没下全的先用旧的或通用图标，下次回到前台再补。
    ///
    /// - Parameters:
    ///   - isSignedIn: 是否已登录，决定连哪套服务器。
    ///   - now: 现在的时刻。
    ///   - endpoint: AI 服务地址；为空时按登录状态取，测试可注入。
    ///   - session: 网络会话；测试可注入。
    func refresh(isSignedIn: Bool, now: Date = .now, endpoint: URL? = nil, session: URLSession = .shared) async {
        if endpoint == nil {
            guard !Self.isDisabled else { return }
            if let fetchedAt, now.timeIntervalSince(fetchedAt) < Self.refreshInterval { return }
        }
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        guard let data = await ScreenshotServerContent.fetch(
            Self.path, isSignedIn: isSignedIn, endpoint: endpoint, session: session
        ), let latest = try? JSONDecoder().decode(AccountInstitutionList.self, from: data), latest.isUsable else { return }

        var hasAllLogos = true
        for file in Self.downloadedLogos(in: latest) where logos[file] == nil {
            guard let data = await ScreenshotServerContent.fetch(
                "\(Self.path)/logos/\(file)", isSignedIn: isSignedIn, endpoint: endpoint, session: session
            ), let image = UIImage(data: data) else {
                hasAllLogos = false
                // 断网了、切到后台了就不再一张张等
                if Task.isCancelled { break }
                continue
            }
            logos[file] = image
            storeLogo(data, file: file)
        }

        let merged = merging(latest)
        if merged != list {
            use(merged)
            storeList()
        }
        if hasAllLogos { fetchedAt = now }
    }

    /// 名单里要下载的 logo：去掉和 App 自带的一样的。
    private static func downloadedLogos(in list: AccountInstitutionList) -> [String] {
        list.institutions.compactMap(\.logo).filter { !AccountBundledLogos.files.contains($0) }
    }

    /// 以前给过、这次没给的机构接在后面留着；新 logo 没下到时先用旧的。
    private func merging(_ latest: AccountInstitutionList) -> AccountInstitutionList {
        let previous = Dictionary(
            (list?.institutions ?? []).map { ($0.code, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var merged = latest
        merged.institutions = latest.institutions.map { institution in
            var institution = institution
            if let logo = institution.logo, !AccountBundledLogos.files.contains(logo), logos[logo] == nil,
               let oldLogo = previous[institution.code]?.logo, logos[oldLogo] != nil {
                institution.logo = oldLogo
            }
            return institution
        }
        let codes = Set(latest.institutions.map(\.code))
        merged.institutions += (list?.institutions ?? []).filter { !codes.contains($0.code) }
        return merged
    }

    /// 换上一份名单，重新得出模板。
    private func use(_ list: AccountInstitutionList) {
        self.list = list
        templates = list.institutions.flatMap { institution in
            institution.types.compactMap(AccountType.init(rawValue:)).map { type in
                AccountTemplate(institution: institution, accountType: type)
            }
        }
        templatesByID = Dictionary(templates.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: - 存

    /// 存名单的文件。
    private var listURL: URL? {
        directory?.appending(path: "institutions.json")
    }

    /// 存某张 logo 的文件；文件名已经由 `AccountInstitution.isValid` 核对过格式。
    private func logoURL(_ file: String) -> URL? {
        directory?.appending(path: "logos", directoryHint: .isDirectory).appending(path: file)
    }

    /// 存一张 logo。没存成时这次照常显示，下次启动再下载。
    private func storeLogo(_ data: Data, file: String) {
        guard let url = logoURL(file) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    /// 存名单，再删掉没有机构在用的旧 logo。没存成时这次照常用，下次启动再取。
    private func storeList() {
        guard let listURL, let data = try? JSONEncoder().encode(list) else { return }
        do {
            try FileManager.default.createDirectory(at: listURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: listURL, options: .atomic)
        } catch {
            // 名单没存成就别删旧 logo：本机存的那份还指着它们
            return
        }
        let used = Set(list?.institutions.compactMap(\.logo) ?? [])
        for file in logos.keys where !used.contains(file) {
            logos[file] = nil
            if let url = logoURL(file) { try? FileManager.default.removeItem(at: url) }
        }
    }
}
