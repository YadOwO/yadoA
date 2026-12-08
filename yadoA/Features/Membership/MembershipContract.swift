import Foundation

// 与 yado_ai `GET /v1/store/membership`（会员页）对应的数据契约，结构以服务端 openapi.json 为准。
//
// 会员是 App Store 的自动续期订阅。服务端只管：谁是会员、会员到哪天、每月送的点数；价格和新人首期优惠以 StoreKit 为准。
// 会员交易和点数包一样传 `POST /v1/store/purchases`，响应里多一个 `membership`（见 `AIStorePurchaseResult.membership`）。

/// 会员页：在售档位、购买用的 appAccountToken、当前账号的会员状态。
nonisolated struct AIMembershipPage: Decodable, Equatable, Sendable {
    /// 本产品在当前环境是否开放会员购买；为 false 时不显示开通入口。
    let isEnabled: Bool

    /// 购买时交给 StoreKit 的 appAccountToken，和点数包用的是同一个；没开放时为 nil。
    let appAccountToken: UUID?

    /// 在售的档位，按展示顺序。
    let plans: [AIMembershipPlan]

    /// 会员每月送的点数。
    let monthlyPoints: Int

    /// 每月点数从发放日起的有效天数。
    let pointsValidDays: Int

    /// 当前账号的会员状态；不是会员时为 nil。
    let membership: AIMembershipStatus?

    /// 查询后的点数余额（可能刚补发了当月的会员点数）；旧服务端没给时为 nil。
    let balance: Int?

    private enum CodingKeys: String, CodingKey {
        case isEnabled = "enabled"
        case appAccountToken, plans, monthlyPoints, pointsValidDays, membership, balance
    }

    /// 逐字段创建，供测试和预览使用。
    init(
        isEnabled: Bool,
        appAccountToken: UUID?,
        plans: [AIMembershipPlan],
        monthlyPoints: Int,
        pointsValidDays: Int = 31,
        membership: AIMembershipStatus?,
        balance: Int? = nil
    ) {
        self.isEnabled = isEnabled
        self.appAccountToken = appAccountToken
        self.plans = plans
        self.monthlyPoints = monthlyPoints
        self.pointsValidDays = pointsValidDays
        self.membership = membership
        self.balance = balance
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        appAccountToken = try container.decodeIfPresent(String.self, forKey: .appAccountToken).flatMap(UUID.init(uuidString:))
        // 档位里有客户端解不了的（例如以后新增的周期），只丢掉那一档，不让整个会员页解码失败
        plans = ((try? container.decodeIfPresent([FailablePlan].self, forKey: .plans)) ?? nil)?.compactMap(\.plan) ?? []
        monthlyPoints = max(((try? container.decodeIfPresent(Int.self, forKey: .monthlyPoints)) ?? nil) ?? 0, 0)
        pointsValidDays = max(((try? container.decodeIfPresent(Int.self, forKey: .pointsValidDays)) ?? nil) ?? 0, 0)
        // 会员状态解不了时当作没有（按缓存和 StoreKit 判断），不让整个会员页解码失败
        membership = (try? container.decodeIfPresent(AIMembershipStatus.self, forKey: .membership)) ?? nil
        balance = (try? container.decodeIfPresent(Int.self, forKey: .balance)) ?? nil
    }
}

/// 解码失败时为 nil 的档位，用来跳过客户端不认识的档位。
private nonisolated struct FailablePlan: Decodable, Sendable {
    /// 解出的档位；解不了时为 nil。
    let plan: AIMembershipPlan?

    init(from decoder: Decoder) throws {
        plan = try? AIMembershipPlan(from: decoder)
    }
}

/// 会员的计费周期，与 yado_ai `MEMBERSHIP_PERIODS` 一致。
nonisolated enum AIMembershipPeriod: String, Equatable, Sendable {
    /// 月付。
    case month

    /// 年付。
    case year
}

/// 会员的一档：服务端只给商品 ID、周期和角标，价格、首期优惠以 StoreKit 为准。
nonisolated struct AIMembershipPlan: Decodable, Equatable, Identifiable, Sendable {
    /// 完整的 App Store 商品 ID，例如 `top.yado1225.yadoA.member_yearly`。
    let productID: String

    /// 计费周期。
    let period: AIMembershipPeriod

    /// 角标：限时特惠；没有或客户端不认识时为 nil。
    let badge: AIMembershipPlanBadge?

    var id: String { productID }

    private enum CodingKeys: String, CodingKey {
        case productID = "productId"
        case period, badge
    }

    /// 逐字段创建，供测试和预览使用。
    init(productID: String, period: AIMembershipPeriod, badge: AIMembershipPlanBadge? = nil) {
        self.productID = productID
        self.period = period
        self.badge = badge
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        productID = try container.decode(String.self, forKey: .productID)
        let rawPeriod = try container.decode(String.self, forKey: .period)
        guard let period = AIMembershipPeriod(rawValue: rawPeriod) else {
            throw DecodingError.dataCorruptedError(forKey: .period, in: container, debugDescription: "未知的会员周期")
        }
        self.period = period
        badge = ((try? container.decodeIfPresent(String.self, forKey: .badge)) ?? nil).flatMap(AIMembershipPlanBadge.init(rawValue:))
    }
}

/// 会员档位的角标，与 yado_ai `MEMBERSHIP_PLAN_BADGES` 一致；以后可能增加，客户端不认识的值不显示。
nonisolated enum AIMembershipPlanBadge: String, Equatable, Sendable {
    /// 限时特惠。文案只写「限时特惠」，不写原价、不放划线价。
    case limited
}

/// 当前账号的会员状态（服务端认定）。
nonisolated struct AIMembershipStatus: Decodable, Equatable, Sendable {
    /// 当前这一期的商品 ID。
    let productID: String

    /// 当前这一期的计费周期；服务端认不出时为 nil。
    let period: AIMembershipPeriod?

    /// 当前这一期的到期时刻；自动续费时就是下次扣款时刻。
    let expiresAt: Date

    /// 是否是测试购买（TestFlight、App 审核的沙盒环境）。
    let isSandbox: Bool

    /// 当月会员点数的发放情况；没有时为 nil。
    let monthGrant: AIMembershipGrant?

    private enum CodingKeys: String, CodingKey {
        case productID = "productId"
        case period, expiresAt, environment, monthGrant
    }

    /// 逐字段创建，供测试和预览使用。
    init(productID: String, period: AIMembershipPeriod?, expiresAt: Date, isSandbox: Bool = false, monthGrant: AIMembershipGrant? = nil) {
        self.productID = productID
        self.period = period
        self.expiresAt = expiresAt
        self.isSandbox = isSandbox
        self.monthGrant = monthGrant
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        productID = try container.decode(String.self, forKey: .productID)
        period = ((try? container.decodeIfPresent(String.self, forKey: .period)) ?? nil).flatMap(AIMembershipPeriod.init(rawValue:))
        let rawExpiresAt = try container.decode(String.self, forKey: .expiresAt)
        guard let expiresAt = AIBillingTimestamp.parse(rawExpiresAt) else {
            throw DecodingError.dataCorruptedError(forKey: .expiresAt, in: container, debugDescription: "到期时刻格式不对")
        }
        self.expiresAt = expiresAt
        isSandbox = ((try? container.decodeIfPresent(String.self, forKey: .environment)) ?? nil) == "Sandbox"
        monthGrant = (try? container.decodeIfPresent(AIMembershipGrant.self, forKey: .monthGrant)) ?? nil
    }
}

/// 当月会员点数的发放情况。
nonisolated struct AIMembershipGrant: Decodable, Equatable, Sendable {
    /// 这个月该发的点数。
    let points: Int

    /// 这批点数的过期时刻。
    let expiresAt: Date?

    /// 测试购买没发点数的原因；发了为 nil。
    let withheldReason: AIStoreWithheldReason?

    private enum CodingKeys: String, CodingKey {
        case points, expiresAt, withheldReason
    }

    /// 逐字段创建，供测试和预览使用。
    init(points: Int, expiresAt: Date? = nil, withheldReason: AIStoreWithheldReason? = nil) {
        self.points = points
        self.expiresAt = expiresAt
        self.withheldReason = withheldReason
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        points = try container.decode(Int.self, forKey: .points)
        expiresAt = ((try? container.decodeIfPresent(String.self, forKey: .expiresAt)) ?? nil).flatMap(AIBillingTimestamp.parse)
        // 新增的原因客户端不认识时按「不发放」处理
        let reason = (try? container.decodeIfPresent(String.self, forKey: .withheldReason)) ?? nil
        withheldReason = reason.map { AIStoreWithheldReason(rawValue: $0) ?? .notAllowlisted }
    }
}
