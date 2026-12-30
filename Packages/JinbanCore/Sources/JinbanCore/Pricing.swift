import Foundation

public extension Decimal {
    func rounded(scale: Int = 2) -> Decimal {
        var source = self, result = Decimal()
        NSDecimalRound(&result, &source, scale, .plain)
        return result
    }
    var yuan: String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter.string(from: self as NSDecimalNumber) ?? NSDecimalNumber(decimal: self).stringValue
    }
    var plain: String { NSDecimalNumber(decimal: self).stringValue }
    static func parse(_ text: String, places: Int = 3) throws -> Decimal {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = "^[0-9]+(?:\\.[0-9]{1,\(places)})?$"
        guard trimmed.count <= 16, trimmed.range(of: pattern, options: .regularExpression) != nil,
              let value = Decimal(string: trimmed, locale: Locale(identifier: "en_US_POSIX")),
              value >= 0, value <= 1_000_000_000 else { throw BusinessError.invalid("请输入有效的非负数字，最多 \(places) 位小数。") }
        return value
    }
}

public enum PricingEngine {
    private static func fee(_ mode: FeeMode, rate: Decimal, weight: Decimal, quantity: Int) -> Decimal {
        switch mode { case .perGram: return rate * weight; case .perItem: return rate * Decimal(quantity); case .fixed: return rate; case .none: return 0 }
    }
    public static func calculate(_ input: QuoteInput, rule: PricingRule) throws -> Calculation {
        _ = try rule.validated()
        guard !input.product.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              input.newWeight > 0, input.newWeight <= 100_000, input.oldWeight >= 0, input.oldWeight <= 100_000,
              input.quantity > 0, input.quantity <= 10_000, input.fixedPrice >= 0, input.discount >= 0 else {
            throw BusinessError.invalid("请填写商品、正数克重及有效金额。")
        }
        if input.kind == .exchange && input.oldWeight <= 0 { throw BusinessError.invalid("换款单旧金克重必须大于零。") }
        let newFee = input.kind == .fixedPrice ? 0 : fee(rule.newFeeMode, rate: rule.newFeeRate, weight: input.newWeight, quantity: input.quantity)
        let newMetal = input.kind == .fixedPrice ? input.fixedPrice : input.newWeight * rule.goldPrice
        let oldCredit = input.kind == .exchange ? input.oldWeight * (rule.sameExchangePrice ? rule.goldPrice : rule.oldGoldPrice) : 0
        let oldFee = input.kind == .exchange ? fee(rule.oldFeeMode, rate: rule.oldFeeRate, weight: input.oldWeight, quantity: 1) : 0
        let receipt = (newMetal + newFee + oldFee - oldCredit - input.discount).rounded()
        guard receipt >= 0 else { throw BusinessError.invalid("本单为负补差，需要另行确认退款规则，不能直接完结。") }
        let terms = rule.commission.categoryOverrides[input.category] ?? rule.commission.terms
        let commission: Decimal? = rule.commission.enabled ? terms.reduce(Decimal.zero) { amount, term in
            let base: Decimal
            switch term.basis {
            case .newWeight: base = input.newWeight
            case .additionalWeight: base = max(0, input.newWeight - (input.kind == .exchange ? input.oldWeight : 0))
            case .receipt: base = receipt / 100
            case .newFee: base = newFee / 100
            case .perOrder: base = 1
            }
            return amount + base * term.rate
        }.rounded() : nil
        return Calculation(newMetal: newMetal, newFee: newFee, oldCredit: oldCredit, oldFee: oldFee, discount: input.discount, receipt: receipt, commission: commission)
    }
}
