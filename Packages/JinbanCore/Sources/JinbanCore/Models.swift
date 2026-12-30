import Foundation

public enum BusinessError: LocalizedError, Equatable {
    case invalid(String), forbidden, conflict(String), unsupportedVersion
    public var errorDescription: String? {
        switch self {
        case .invalid(let value): return value
        case .forbidden: return "身份或店铺授权不匹配。"
        case .conflict(let value): return value
        case .unsupportedVersion: return "数据版本不受支持，请先更新应用。"
        }
    }
}

public enum Role: String, Codable, Sendable { case manager, salesperson }
public enum SaleKind: String, CaseIterable, Codable, Sendable {
    case byWeight, fixedPrice, exchange
    public var title: String {
        switch self { case .byWeight: return "按克销售"; case .fixedPrice: return "一口价"; case .exchange: return "换款补差" }
    }
}
public enum OrderState: String, Codable, Sendable { case draft, completed, voided, returned }
public enum FeeMode: String, CaseIterable, Codable, Sendable {
    case perGram, perItem, fixed, none
    public var title: String {
        switch self { case .perGram: return "按克"; case .perItem: return "按件"; case .fixed: return "固定金额"; case .none: return "不收取" }
    }
}
public enum CommissionBasis: String, CaseIterable, Codable, Sendable {
    case newWeight, additionalWeight, receipt, newFee, perOrder
    public var title: String {
        switch self {
        case .newWeight: return "新品克重 × 元/克"
        case .additionalWeight: return "新增克重 × 元/克"
        case .receipt: return "实收金额 × 百分比"
        case .newFee: return "新品工费 × 百分比"
        case .perOrder: return "每单固定金额"
        }
    }
}
public struct CommissionTerm: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var basis: CommissionBasis
    public var rate: Decimal
    public init(basis: CommissionBasis = .newWeight, rate: Decimal = 0) { self.basis = basis; self.rate = rate }
}
public struct CommissionRule: Codable, Equatable, Sendable {
    public var enabled = false
    public var terms: [CommissionTerm] = []
    public var categoryOverrides: [String: [CommissionTerm]] = [:]
    public init() {}
}
public struct PricingRule: Codable, Equatable, Sendable {
    public var version = 1
    public var goldPrice: Decimal = 918
    public var sameExchangePrice = true
    public var oldGoldPrice: Decimal = 918
    public var newFeeMode: FeeMode = .perGram
    public var newFeeRate: Decimal = 90
    public var oldFeeMode: FeeMode = .perGram
    public var oldFeeRate: Decimal = 36
    public var commission = CommissionRule()
    public var commissionProof: Data?
    public var commissionSignature: Data?
    public var closingHour = 21
    public var closingMinute = 30
    public init() {}
    public func validated() throws -> Self {
        guard version > 0, goldPrice > 0, oldGoldPrice >= 0, newFeeRate >= 0, oldFeeRate >= 0,
              closingHour >= 0, closingHour < 24, closingMinute >= 0, closingMinute < 60 else {
            throw BusinessError.invalid("请检查金价、工费和下班时间。")
        }
        for terms in [commission.terms] + Array(commission.categoryOverrides.values) {
            for term in terms {
                guard term.rate >= 0,
                      ![.receipt, .newFee].contains(term.basis) || term.rate <= 100 else {
                    throw BusinessError.invalid("提成参数不得为负，百分比范围为 0～100。")
                }
            }
        }
        if commission.enabled && commission.terms.isEmpty && commission.categoryOverrides.isEmpty {
            throw BusinessError.invalid("启用提成后，请至少添加一条规则。")
        }
        return self
    }
}
public struct StoreProfile: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var ownerPublicKey: Data
    public var pricing: PricingRule
    public init(id: UUID = UUID(), name: String, ownerPublicKey: Data, pricing: PricingRule = PricingRule()) {
        self.id = id; self.name = name; self.ownerPublicKey = ownerPublicKey; self.pricing = pricing
    }
}
public struct Membership: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var storeID: UUID
    public var name: String
    public var role: Role
    public var publicKey: Data
    public var active: Bool
    public var enrollmentID: UUID?
    public init(id: UUID = UUID(), storeID: UUID, name: String, role: Role, publicKey: Data, active: Bool = true, enrollmentID: UUID? = nil) {
        self.id = id; self.storeID = storeID; self.name = name; self.role = role; self.publicKey = publicKey; self.active = active; self.enrollmentID = enrollmentID
    }
}
public struct Customer: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var storeID: UUID
    public var ownerID: UUID
    public var name: String
    public var phone = ""
    public var note = ""
    public var budget = ""
    public var ringSize = ""
    public var followUp: Date?
    public var history: [String] = []
    public init(storeID: UUID, ownerID: UUID, name: String) { self.storeID = storeID; self.ownerID = ownerID; self.name = name }
}
public struct Product: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var storeID: UUID
    public var name: String
    public var category = "黄金首饰"
    public var weight: Decimal = 0
    public var photoFilename: String?
    public init(storeID: UUID, name: String) { self.storeID = storeID; self.name = name }
}
public struct QuoteInput: Codable, Equatable, Sendable {
    public var kind: SaleKind = .exchange
    public var product = "足金戒指"
    public var category = "黄金首饰"
    public var customerName = ""
    public var customerPhone = ""
    public var newWeight: Decimal = Decimal(string: "3.2")!
    public var oldWeight: Decimal = 3
    public var quantity = 1
    public var fixedPrice: Decimal = 0
    public var discount: Decimal = 0
    public var note = ""
    public init() {}
}
public struct Calculation: Codable, Equatable, Sendable {
    public var newMetal: Decimal
    public var newFee: Decimal
    public var oldCredit: Decimal
    public var oldFee: Decimal
    public var discount: Decimal
    public var receipt: Decimal
    public var commission: Decimal?
}
public struct AuditEvent: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var date: Date
    public var actorID: UUID
    public var action: String
    public var reason: String
    public init(date: Date = Date(), actorID: UUID, action: String, reason: String = "") {
        self.date = date; self.actorID = actorID; self.action = action; self.reason = reason
    }
}
public struct OrderRevision: Codable, Equatable, Sendable {
    public var revision: Int
    public var input: QuoteInput
    public var rule: PricingRule
    public var calculation: Calculation?
    public var state: OrderState
    public var updatedAt: Date
}
public struct Order: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var storeID: UUID
    public var authorID: UUID
    public var authorName: String
    public var revision = 1
    public var state: OrderState = .draft
    public var input: QuoteInput
    public var rule: PricingRule
    public var calculation: Calculation?
    public var createdAt: Date
    public var updatedAt: Date
    public var completedAt: Date?
    public var history: [OrderRevision] = []
    public var audit: [AuditEvent] = []
    public var acknowledgedRevision = 0
    public var receivedAt: Date?
    public init(id: UUID = UUID(), storeID: UUID, authorID: UUID, authorName: String, input: QuoteInput, rule: PricingRule, date: Date = Date()) {
        self.id = id; self.storeID = storeID; self.authorID = authorID; self.authorName = authorName; self.input = input; self.rule = rule; self.createdAt = date; self.updatedAt = date
    }
    public var isUploadable: Bool { state != .draft && calculation != nil && completedAt != nil }
    public var needsSync: Bool { isUploadable && acknowledgedRevision < revision }
    public var netReceipt: Decimal { state == .completed ? calculation?.receipt ?? 0 : 0 }
    public var netWeight: Decimal { state == .completed ? input.newWeight : 0 }
    public var netCommission: Decimal? { calculation?.commission.map { state == .completed ? $0 : 0 } }
}
