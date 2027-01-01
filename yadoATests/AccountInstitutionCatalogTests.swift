import Foundation
import Testing
import UIKit
@testable import yadoA

/// 服务端下发的银行、钱包名单：取到了就用它，没取到用自带的；机构只加不减，存在本机。
@MainActor
struct AccountInstitutionCatalogTests {
    /// 简体中文。
    private let chinese = Locale(identifier: "zh-Hans")

    /// 一家银行在响应里的样子。
    private func bank(
        _ code: String, _ name: String, types: String = #"["debitCard","creditCard"]"#, logo: String? = nil
    ) -> String {
        let logoValue = logo.map { "\"\($0)\"" } ?? "null"
        return """
        {"code":"\(code)","types":\(types),"isBank":true,\
        "names":{"zh-Hans":"\(name)","zh-Hant":"\(name)（繁）","en":"\(name) EN"},\
        "keywords":["\(name)"],"logo":\(logoValue)}
        """
    }

    /// 整份名单：大陆列出 `listed` 这几家储蓄卡，其他地区只有 PayPal。
    private func body(_ banks: [String], listed: [String]) -> Data {
        let codes = listed.map { "\"\($0)\"" }.joined(separator: ",")
        return Data("""
        {"institutions":[\(banks.joined(separator: ","))],\
        "lineups":[{"region":"CN","wallets":[],"banks":[\(codes)],"credits":[]}],\
        "defaultLineup":{"wallets":["paypal"],"banks":[],"credits":[]}}
        """.utf8)
    }

    /// 从只回这份内容的服务取一次，返回服务地址。
    @discardableResult
    private func refresh(_ catalog: AccountInstitutionCatalog, body: Data, statusCode: Int = 200) async -> URL {
        let endpoint = StubURLProtocol.register(statusCode: statusCode, body: body)
        await catalog.refresh(isSignedIn: false, endpoint: endpoint, session: StubURLProtocol.makeSession())
        return endpoint
    }

    /// 临时目录。
    private func makeDirectory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "institutions-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    @Test("从没取到过时都用自带的")
    func fallsBackToBuiltIn() {
        let catalog = AccountInstitutionCatalog(directory: makeDirectory())
        #expect(catalog.lineup(region: "CN") == nil)
        #expect(catalog.regionCodes == nil)
        #expect(catalog.template(id: "debitCard.cmb") == nil)
        #expect(AccountInstitutionCatalog.shared.list == nil)
        #expect(AccountTemplate.all.map(\.id) == AccountTemplate.builtIn.map(\.id))
    }

    @Test("取到以后顺序、名称都听服务端的，不带账号")
    func usesServedList() async throws {
        let catalog = AccountInstitutionCatalog(directory: nil)
        let endpoint = await refresh(
            catalog, body: body([bank("cmb", "招行"), bank("psbc", "邮储银行")], listed: ["psbc", "cmb"])
        )
        #expect(catalog.lineup(region: "CN")?.bankCodes == ["psbc", "cmb"])
        #expect(catalog.lineup(region: "DE")?.walletCodes == ["paypal"])
        #expect(catalog.lineup(region: nil)?.walletCodes == ["paypal"])
        #expect(catalog.regionCodes == ["CN"])

        let template = try #require(catalog.template(id: "debitCard.cmb"))
        #expect(template.isBank)
        #expect(template.name(locale: chinese) == "招行")
        #expect(template.name(locale: Locale(identifier: "zh-Hant")) == "招行（繁）")
        #expect(template.name(locale: Locale(identifier: "en")) == "招行 EN")

        let request = try #require(StubURLProtocol.recordedRequests(for: endpoint).first)
        #expect(request.url?.path() == "/v1/yadoa/account-institutions")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test("logo 和自带的一样时用自带的，不下载；换了新图、没下到之前也先用自带的")
    func reusesBundledLogos() async throws {
        let bundled = try #require(AccountBundledLogos.files.first { $0.hasPrefix("cmb-") })
        let catalog = AccountInstitutionCatalog(directory: nil)
        let endpoint = await refresh(catalog, body: body([bank("cmb", "招商银行", logo: bundled)], listed: ["cmb"]))
        #expect(StubURLProtocol.recordedRequests(for: endpoint).count == 1)
        let same = try #require(catalog.template(id: "debitCard.cmb"))
        #expect(same.brandImageName == "BrandCMB")
        #expect(same.logoFile == nil)

        // 这个地址不管取什么都回名单，新 logo 解不出图片
        await refresh(catalog, body: body([bank("cmb", "招商银行", logo: "cmb-0a1b2c3d4e5f.png")], listed: ["cmb"]))
        let changed = try #require(catalog.template(id: "debitCard.cmb"))
        #expect(changed.logoFile == "cmb-0a1b2c3d4e5f.png")
        #expect(catalog.brandImage(named: changed.brandImageName, logoFile: changed.logoFile) != nil)
    }

    @Test("自带的每家机构都登记了 logo 指纹")
    func everyBundledLogoIsRegistered() {
        let registered = Set(AccountBundledLogos.files.compactMap { $0.split(separator: "-").first.map(String.init) })
        let codes = Set(
            AccountTemplate.builtIn.filter { $0.brandImageName != nil }
                .compactMap { $0.id.split(separator: ".").last.map(String.init) }
        )
        #expect(registered == codes)
    }

    @Test("自带的里没有、logo 也没下到的，显示通用图标")
    func missingLogoFallsBack() async throws {
        let catalog = AccountInstitutionCatalog(directory: nil)
        await refresh(catalog, body: body([bank("psbc", "邮储银行", logo: "psbc-0a1b2c3d4e5f.png")], listed: ["psbc"]))
        let template = try #require(catalog.template(id: "debitCard.psbc"))
        #expect(catalog.brandImage(named: template.brandImageName, logoFile: template.logoFile) == nil)
        #expect(template.symbolName == "building.columns.fill")
    }

    @Test("写错的那一家跳过，不影响别家；不认识的、没有机构可选的账户类型也跳过")
    func skipsBadItems() async {
        let catalog = AccountInstitutionCatalog(directory: nil)
        await refresh(catalog, body: body([
            #"{"code":"broken"}"#,
            bank("other", "其他"),
            bank("../up", "路径"),
            bank("cib", "兴业银行", logo: "../../secret.png"),
            bank("webank", "微众银行", types: #"["debitCard","cash","futureType"]"#),
        ], listed: ["webank"]))
        #expect(catalog.templates.map(\.id) == ["debitCard.webank"])
    }

    @Test("是不是信用支付听服务端的；旧的服务端没写时按自带的代码认")
    func servedPayLater() async throws {
        /// 一家只有信用账户的机构，`flag` 是多带的字段。
        func credit(_ code: String, flag: String) -> String {
            """
            {"code":"\(code)","types":["creditCard"],"isBank":false,\(flag)\
            "names":{"zh-Hans":"名","zh-Hant":"名","en":"Name"},"keywords":[],"logo":null}
            """
        }
        let catalog = AccountInstitutionCatalog(directory: nil)
        await refresh(catalog, body: body([
            credit("newone", flag: #""isPayLater":true,"#),
            credit("amex", flag: #""isPayLater":false,"#),
            credit("huabei", flag: ""),
        ], listed: []))
        let newOne = try #require(catalog.template(id: "creditCard.newone"))
        let amex = try #require(catalog.template(id: "creditCard.amex"))
        let huabei = try #require(catalog.template(id: "creditCard.huabei"))
        #expect(newOne.isPayLater)
        #expect(!amex.isPayLater)
        #expect(huabei.isPayLater)
    }

    @Test("服务端不再给的机构：不列出来，建好的账户照常认得")
    func neverForgets() async {
        let catalog = AccountInstitutionCatalog(directory: nil)
        await refresh(catalog, body: body([bank("psbc", "邮储银行"), bank("cib", "兴业银行")], listed: ["psbc", "cib"]))
        await refresh(catalog, body: body([bank("cib", "兴业银行")], listed: ["cib"]))
        #expect(catalog.lineup(region: "CN")?.bankCodes == ["cib"])
        #expect(catalog.template(id: "debitCard.psbc") != nil)
    }

    @Test("出错、回空名单时保留手上的；重新启动还在")
    func keepsStoredList() async {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let catalog = AccountInstitutionCatalog(directory: directory)
        await refresh(catalog, body: body([bank("psbc", "邮储银行")], listed: ["psbc"]))
        await refresh(catalog, body: body([bank("cib", "兴业银行")], listed: ["cib"]), statusCode: 503)
        await refresh(catalog, body: body([], listed: []))
        #expect(catalog.lineup(region: "CN")?.bankCodes == ["psbc"])
        #expect(AccountInstitutionCatalog(directory: directory).list == catalog.list)
    }

    @Test("下载过的 logo 断网也能显示；换了新图没下到时先用旧的")
    func storedLogoSurvives() async throws {
        let directory = makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let logos = directory.appending(path: "logos", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: logos, withIntermediateDirectories: true)
        let png = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).pngData { $0.fill(CGRect(x: 0, y: 0, width: 4, height: 4)) }
        try png.write(to: logos.appending(path: "psbc-aaaaaaaaaaaa.png"))
        try body([bank("psbc", "邮储银行", logo: "psbc-aaaaaaaaaaaa.png")], listed: ["psbc"])
            .write(to: directory.appending(path: "institutions.json"))

        let catalog = AccountInstitutionCatalog(directory: directory)
        #expect(catalog.brandImage(named: nil, logoFile: "psbc-aaaaaaaaaaaa.png") != nil)

        await refresh(catalog, body: body([bank("psbc", "邮储银行", logo: "psbc-bbbbbbbbbbbb.png")], listed: ["psbc"]))
        #expect(catalog.template(id: "debitCard.psbc")?.logoFile == "psbc-aaaaaaaaaaaa.png")
    }

    @Test("截图里的付款方式：识别规则里没有的银行照着建，没有信用卡的写着信用卡时建成「其他银行」")
    func screenshotRecognizesServedBanks() async throws {
        let catalog = AccountInstitutionCatalog(directory: nil)
        await refresh(catalog, body: body(
            [bank("pingan", "平安银行"), bank("webank", "微众银行", types: #"["debitCard"]"#)], listed: ["pingan", "webank"]
        ))
        func detect(_ method: String) -> ScreenshotNewAccount? {
            ScreenshotNewAccount.detect(paymentMethod: method, wallet: nil, in: [], extraCards: catalog.screenshotCards)
        }
        let debit = try #require(detect("平安银行储蓄卡(5678)"))
        #expect(debit.templateIDs == ["debitCard.pingan"])
        #expect(debit.note == nil)
        #expect(detect("平安银行(5678)")?.templateIDs == ["debitCard.pingan", "creditCard.pingan"])
        #expect(detect("微众银行(5678)")?.templateIDs == ["debitCard.webank"])
        let credit = try #require(detect("微众银行信用卡(5678)"))
        #expect(credit.templateIDs == ["creditCard.other"])
        #expect(credit.note == "微众银行信用卡")
    }
}
