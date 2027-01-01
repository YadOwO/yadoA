import Foundation
import SwiftData

/// 账户草稿无法转换为持久化模型时的领域校验错误。
enum AccountValidationError: Error, Equatable {
    /// 清理后的账户名称为空。
    case emptyName
    /// 金额为空、为负数、超过两位小数，或不符合当前语言环境的十进制格式。
    case invalidAmount
    /// 所选模板缺失、与账户类型不匹配或不是当前支持的稳定模板。
    case invalidTemplate
}

/// SwiftData 本地财务 schema 中的账户实体。
@Model
final class Account {
    /// 跨启动、列表和详情导航保持稳定的账户标识。
    @Attribute(.unique) var id: UUID

    /// `AccountType.rawValue` 的持久化值；未知值由展示层安全降级。
    var typeRawValue: String

    /// 静态账户模板的稳定标识；直接创建的账户没有模板。
    var templateID: String?

    /// 去除首尾空白后的账户展示名称。
    var name: String

    /// 去除首尾空白后的可选备注。
    var note: String?

    /// 最多四位数字组成的可选卡号后缀。
    var lastFourDigits: String?

    /// 当前余额，是「期初余额 + 全部流水影响」的本地缓存；支出或手动调整后允许为负。
    ///
    /// 不参与同步：各端由 `AccountBalanceRebuilder` 按期初余额和流水重算，避免并发记账互相覆盖。
    var balance: Decimal

    /// 建账时填写的期初余额，创建后不再改变；与流水一起推导出 `balance`。
    var openingBalance: Decimal

    /// 账本币种（主货币）的 ISO 4217 代码：所有账户都和账本币种一致，外币账户也一样。
    ///
    /// 账本币种就是从「最早建的账户」的这个字段推出来的，同步、改币种时也会把所有账户的它统一成账本币种，
    /// 所以外币账户自己的币种不写在这里，而是另存在 `foreignCurrencyCode`；显示余额用 `balanceCurrencyCode`。
    var currencyCode: String

    /// 外币账户自己的币种（ISO 4217），例如一张欧元卡是 `EUR`；普通账户为 `nil`。
    ///
    /// 外币账户的期初余额、余额、余额调整和转账金额都按这个币种记；收支流水的 `amount` 仍是主货币金额，
    /// 原币字段记的就是这个币种的金额，余额按原币增减。和账本币种相同或格式不对时按普通账户处理，见 `isForeignCurrency`。
    /// 建账时选（会员功能），之后只有账户还没有任何流水时才能改。规则见 `docs/rules/multi-currency-rules.md`。
    var foreignCurrencyCode: String?

    /// 账户首次成功保存的时间。
    var createdAt: Date

    /// 账户资料最近一次成功更新的时间；余额流水活动不会修改该字段。
    var updatedAt: Date

    /// 账户停用时间；为空表示账户仍处于启用状态。
    var deactivatedAt: Date?

    /// 用户是否关掉了这个账户的「计入净资产」：公积金、替别人保管的钱、押金、待报销的垫付这类不算自己的钱。
    ///
    /// 默认 `false` 即计入，老账户、旧备份和旧版本同步来的记录缺这一项时都按计入处理。
    /// 不计入的账户照常显示在账户列表、照常记账、转账和调余额，只是不进净资产汇总、净资产走势和资产分析，
    /// 口径统一看 `countsTowardNetWorth`。
    var excludedFromNetWorth: Bool = false

    /// 已知持久化类型对应的账户类型；未来或损坏的值返回 `nil`。
    var accountType: AccountType? {
        AccountType(rawValue: typeRawValue)
    }

    /// 是不是外币账户：`foreignCurrencyCode` 格式正确，且和账本币种不同。「不关联账户」永远不是。
    var isForeignCurrency: Bool {
        guard !isUnlinked, let foreignCurrencyCode else { return false }
        return foreignCurrencyCode != currencyCode && BookkeepingCurrency.isWellFormed(foreignCurrencyCode)
    }

    /// 余额用的币种：外币账户是它自己的币种，其余是账本币种。账户余额、期初余额、余额调整、转账金额都按它格式化。
    var balanceCurrencyCode: String {
        isForeignCurrency ? foreignCurrencyCode ?? currencyCode : currencyCode
    }

    /// 账户当前是否可用于日常账户列表和记账入口。
    var isActive: Bool { deactivatedAt == nil }

    /// 账户是否计入资产、负债和净资产：启用中、不是「不关联账户」，且用户没有关掉「计入净资产」。
    ///
    /// 账户页汇总卡片、净资产走势和资产分析页统一按它取账户，口径保持一致。
    var countsTowardNetWorth: Bool {
        isActive && !isUnlinked && !excludedFromNetWorth
    }

    /// 账户当前是否具备默认记账账户资格。
    var isEligibleForDefault: Bool {
        isActive && accountType?.isEligibleForDefault == true
    }

    /// 账户当前是否可以被已知的财务写入流程选中。
    var supportsBookkeeping: Bool {
        isActive && accountType?.supportsBookkeeping == true
    }

    /// 账户当前能否接收收支、周期记账等写入：在 `supportsBookkeeping` 的基础上，还要求账户的 `currencyCode` 和账本币种一致。
    ///
    /// 外币账户的 `currencyCode` 也是账本币种（自己的币种在 `foreignCurrencyCode`），所以照样能记账，记的时候按原币记。
    /// 「不关联账户」不是已知账户类型，但可以记收支（只是不动余额），这里单独放行。
    /// 记账表单、首页、搜索、周期记账和语音判断「这个账户能不能记进去 / 改进去」时统一使用该方法，
    /// 与 `LocalExpenseRepository` 写入前的账户校验保持一致。
    /// - Parameter ledgerCurrencyCode: 当前账本币种；视图取环境值 `ledgerCurrencyCode`，非视图代码由调用方传入。
    /// - Returns: 账户能接收收支写入时为 `true`。
    func acceptsBookkeepingEntries(ledgerCurrencyCode: String) -> Bool {
        (supportsBookkeeping || (isUnlinked && isActive)) && currencyCode == ledgerCurrencyCode
    }

    /// 是否是系统内置的「不关联账户」。
    ///
    /// 收支记到它上面时只计入收支统计，不改变任何余额；它不属于用户的资产，
    /// 不出现在账户列表、净资产、转账和默认账户里，也不能改名、调余额、停用或删除。
    var isUnlinked: Bool { id == Self.unlinkedID }

    /// 直接构造已完成校验的持久化账户。
    ///
    /// `openingBalance` 为空时取 `balance`，即新建账户的期初余额等于当前余额。
    init(
        id: UUID,
        typeRawValue: String,
        templateID: String?,
        name: String,
        note: String?,
        lastFourDigits: String?,
        balance: Decimal,
        openingBalance: Decimal? = nil,
        currencyCode: String,
        createdAt: Date,
        updatedAt: Date,
        deactivatedAt: Date? = nil,
        excludedFromNetWorth: Bool = false,
        foreignCurrencyCode: String? = nil
    ) {
        self.id = id
        self.typeRawValue = typeRawValue
        self.templateID = templateID
        self.name = name
        self.note = note
        self.lastFourDigits = lastFourDigits
        self.balance = balance
        self.openingBalance = openingBalance ?? balance
        self.currencyCode = currencyCode
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deactivatedAt = deactivatedAt
        self.excludedFromNetWorth = excludedFromNetWorth
        self.foreignCurrencyCode = foreignCurrencyCode
    }

    /// 校验并清理表单草稿，生成尚未插入 context 的账户。
    ///
    /// - Parameters:
    ///   - draft: 创建流程持有的原始草稿；其 UUID 会原样复用。草稿选了外币（`foreignCurrencyCode`）时建成外币账户，
    ///     期初余额的小数位按外币限制。
    ///   - currencyCode: 当前账本币种；草稿没选外币时期初余额的小数位按它限制。
    ///   - locale: 解析金额时使用的语言环境。
    ///   - now: 注入的创建和更新时间，便于确定性测试。
    /// - Returns: 已完成领域校验和字段清理的账户。
    /// - Throws: 名称或金额不符合持久化约束时抛出 `AccountValidationError`。
    static func validating(
        draft: AccountDraft,
        currencyCode: String,
        locale: Locale = .current,
        now: Date = .now
    ) throws -> Account {
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw AccountValidationError.emptyName }
        // 选的外币和账本币种相同时就是普通账户
        let foreignCurrencyCode = normalizedForeignCurrencyCode(draft.foreignCurrencyCode, ledgerCurrencyCode: currencyCode)
        guard let balance = AccountDraft.openingBalance(
            from: draft.amountText,
            locale: locale,
            fractionDigits: BookkeepingCurrency.inputFractionDigits(for: foreignCurrencyCode ?? currencyCode)
        ) else {
            throw AccountValidationError.invalidAmount
        }
        if draft.accountType.requiresTemplateSelection {
            guard let template = draft.template,
                  template.accountType == draft.accountType,
                  AccountTemplate.template(id: template.id) != nil
            else { throw AccountValidationError.invalidTemplate }
        } else if draft.template != nil {
            throw AccountValidationError.invalidTemplate
        }

        return Account(
            id: draft.id,
            typeRawValue: draft.accountType.rawValue,
            templateID: draft.template?.id,
            name: name,
            note: sanitizedOptionalText(draft.note),
            lastFourDigits: sanitizedLastFourDigits(draft.lastFourDigits),
            balance: balance,
            currencyCode: currencyCode,
            createdAt: now,
            updatedAt: now,
            deactivatedAt: nil,
            foreignCurrencyCode: foreignCurrencyCode
        )
    }

    /// 将空白可选文本归一为 `nil`，其余内容去除首尾空白。
    private static func sanitizedOptionalText(_ value: String) -> String? {
        let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    /// 仅保留卡号输入中的前四位数字，并将空结果归一为 `nil`。
    private static func sanitizedLastFourDigits(_ value: String) -> String? {
        let cleaned = String(value.filter(\.isWholeNumber).prefix(4))
        return cleaned.isEmpty ? nil : cleaned
    }
}

extension Account {
    /// 「不关联账户」的固定 UUID；各设备用同一个值，同步时不会各建一个。
    static let unlinkedID = UUID(uuidString: "00000000-0000-0000-0000-0000000000AA")!

    /// 「不关联账户」持久化的类型值。
    ///
    /// 故意不加进 `AccountType`：解析为未知类型后，转账、调余额、默认账户、余额重算这些按已知类型工作的流程自然把它排除在外；
    /// 旧版本 App 同步到它时也只当成一个余额为 0 的未知账户，不影响净资产。
    static let unlinkedTypeRawValue = "unlinked"

    /// 生成尚未插入 context 的「不关联账户」：余额恒为 0，名称按当前语言预填。
    ///
    /// 只在第一次有收支要记到它上面时创建，见 `ModelContext.unlinkedAccount(locale:now:)`。
    /// - Parameters:
    ///   - currencyCode: 账户使用的币种，即当前账本币种。
    ///   - locale: 预填名称使用的语言环境。
    ///   - now: 注入的创建时间。
    /// - Returns: 新的「不关联账户」。
    static func makeUnlinked(currencyCode: String, locale: Locale = .current, now: Date = .now) -> Account {
        Account(
            id: unlinkedID,
            typeRawValue: unlinkedTypeRawValue,
            templateID: nil,
            name: AccountLocalization.string("account.unlinked.name", locale: locale),
            note: nil,
            lastFourDigits: nil,
            balance: 0,
            openingBalance: 0,
            currencyCode: currencyCode,
            createdAt: now,
            updatedAt: now,
            deactivatedAt: nil
        )
    }

    /// 面向用户展示的账户名称，记账详情、搜索、AI 对话等单独写出账户名的地方都用它（或 `displayNames(for:locale:)`）。
    ///
    /// 「不关联账户」的名称按当前语言取词，不读创建时写进 `name` 的文案，切换语言或从另一种语言的设备同步后也不会串语言；
    /// 银行卡、信用卡按 `displayName(accountType:templateID:name:locale:)` 显示机构名称，银行的卡带上卡种；
    /// 其他账户返回用户填的名称。
    /// - Parameter locale: 解析名称使用的语言环境。
    /// - Returns: 展示用的账户名称，不带卡号尾号。
    func localizedName(locale: Locale = .current) -> String {
        if isUnlinked { return AccountLocalization.string("account.unlinked.name", locale: locale) }
        return Self.displayName(accountType: accountType, templateID: templateID, name: name, locale: locale)
    }

    /// 由账户字段得出展示名称，账户页的行和其他地方共用这条规则。
    ///
    /// 银行卡、信用卡不能改名，固定显示机构名称（按当前语言取，不读创建时存的 `name`）；
    /// 机构是银行时再带上卡种，例如「招商银行储蓄卡」「招商银行信用卡」，同一家银行的两种卡一眼分得清，
    /// AI 拿到的也是这个名字。花呗、Amex 这类只有信用账户的机构不带卡种；「其他信用支付」显示用户填的名称。
    /// 模板找不到时退回存的名称。
    /// - Parameters:
    ///   - accountType: 账户类型；未知类型为 `nil`。
    ///   - templateID: 账户存的模板编号。
    ///   - name: 账户存的名称。
    ///   - locale: 文案使用的语言环境。
    /// - Returns: 展示用的账户名称，不带卡号尾号。
    static func displayName(accountType: AccountType?, templateID: String?, name: String, locale: Locale) -> String {
        guard let accountType,
              let template = AccountTemplate.template(id: templateID, matching: accountType),
              !template.allowsCustomName
        else { return name }
        let institution = template.name(locale: locale)
        guard template.isBank else { return institution }
        return String(
            format: AccountLocalization.string("account.name.bank_card_format", locale: locale),
            locale: locale,
            institution,
            accountType.title(locale: locale)
        )
    }

    /// 一批账户各自的展示名称：先取 `localizedName(locale:)`，有几个账户名称相同时，填了卡号尾号的再在后面加上尾号，
    /// 例如两张招行储蓄卡显示成「招商银行储蓄卡（1234）」「招商银行储蓄卡（5678）」。
    ///
    /// 传入全部账户（含停用的），同一个账户在各处的名称才一致；只拿得到一个账户的地方直接用 `localizedName(locale:)`。
    /// 账户页、选账户的列表每一行下面已经写了尾号，名称不加。
    /// - Parameters:
    ///   - accounts: 本机的全部账户。
    ///   - locale: 文案使用的语言环境。
    /// - Returns: 账户 ID 到展示名称；同一个 ID 出现多次时以第一次为准。
    static func displayNames(for accounts: some Sequence<Account>, locale: Locale = .current) -> [UUID: String] {
        var baseNames: [UUID: String] = [:]
        var sameNameCounts: [String: Int] = [:]
        var lastFourDigits: [UUID: String] = [:]
        for account in accounts where baseNames[account.id] == nil {
            let name = account.localizedName(locale: locale)
            baseNames[account.id] = name
            sameNameCounts[name, default: 0] += 1
            if let digits = account.lastFourDigits, !digits.isEmpty {
                lastFourDigits[account.id] = digits
            }
        }
        let format = AccountLocalization.string("account.name.last_four_format", locale: locale)
        var names = baseNames
        for (id, name) in baseNames where sameNameCounts[name, default: 0] > 1 {
            guard let digits = lastFourDigits[id] else { continue }
            names[id] = String(format: format, locale: locale, name, digits)
        }
        return names
    }

    /// 将资料编辑草稿应用到现有账户（所属机构、名称、备注、卡号后四位、「计入净资产」和外币币种），保留余额、类型和创建时间。
    ///
    /// 机构只能换成同一账户类型的另一家；没换时不检查，老账户存着已经下架的模板编号也能照常改别的资料。
    /// 改币种只换符号、不换算余额；账户已经有流水时不能改，由调用方（`LocalAccountRepository`）先检查。
    /// - Parameters:
    ///   - draft: 已有账户资料编辑草稿。
    ///   - now: 注入的资料更新时间，便于确定性测试。
    /// - Throws: 名称清理后为空时抛出 `AccountValidationError.emptyName`；
    ///   换的机构不存在或类型不符时抛出 `AccountValidationError.invalidTemplate`。
    func applying(
        _ draft: AccountEditDraft,
        now: Date = .now
    ) throws {
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw AccountValidationError.emptyName }
        if draft.templateID != templateID {
            guard AccountTemplate.template(id: draft.templateID, matching: accountType) != nil else {
                throw AccountValidationError.invalidTemplate
            }
            templateID = draft.templateID
        }

        self.name = name
        note = Self.sanitizedOptionalText(draft.note)
        lastFourDigits = Self.sanitizedLastFourDigits(draft.lastFourDigits)
        excludedFromNetWorth = !draft.countsTowardNetWorth
        if !isUnlinked {
            foreignCurrencyCode = Self.normalizedForeignCurrencyCode(draft.foreignCurrencyCode, ledgerCurrencyCode: currencyCode)
        }
        updatedAt = now
    }

    /// 把选的外币归一：等于账本币种或格式不对时为 `nil`（普通账户）。
    ///
    /// - Parameters:
    ///   - code: 选的外币代码。
    ///   - ledgerCurrencyCode: 账本币种。
    /// - Returns: 要存进 `foreignCurrencyCode` 的值。
    static func normalizedForeignCurrencyCode(_ code: String?, ledgerCurrencyCode: String) -> String? {
        guard let code, code != ledgerCurrencyCode, BookkeepingCurrency.isWellFormed(code) else { return nil }
        return code
    }
}
