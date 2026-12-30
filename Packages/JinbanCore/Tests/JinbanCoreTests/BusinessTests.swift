import XCTest
@testable import JinbanCore

final class BusinessTests: XCTestCase {
    let storeID = UUID()
    func member(_ role: Role = .salesperson) -> Membership { Membership(storeID: storeID, name: "测试销售", role: role, publicKey: Data([1])) }
    func completed(_ actor: Membership, input: QuoteInput = QuoteInput(), rule: PricingRule = PricingRule()) throws -> Order {
        try OrderActions.complete(Order(storeID: actor.storeID, authorID: actor.id, authorName: actor.name, input: input, rule: rule), actor: actor)
    }
    func testAgreedExchangeIsExactly579Point60() throws {
        let result = try PricingEngine.calculate(QuoteInput(), rule: PricingRule())
        XCTAssertEqual(result.newMetal + result.newFee, Decimal(string: "3225.6"))
        XCTAssertEqual(result.oldFee, 108); XCTAssertEqual(result.oldCredit, 2754)
        XCTAssertEqual(result.receipt, Decimal(string: "579.60")); XCTAssertNil(result.commission)
    }
    func testDecimalArithmeticAndRounding() throws {
        XCTAssertEqual(try Decimal.parse("0.1") + Decimal.parse("0.2"), Decimal(string: "0.3"))
        XCTAssertEqual(Decimal(string: "2.675")!.rounded(), Decimal(string: "2.68"))
        XCTAssertThrowsError(try Decimal.parse("nan")); XCTAssertThrowsError(try Decimal.parse("-1"))
        XCTAssertThrowsError(try Decimal.parse("1.1234")); XCTAssertThrowsError(try Decimal.parse("1e9"))
    }
    func testSeparatePricesAndFixedFee() throws {
        var rule = PricingRule(); rule.sameExchangePrice = false; rule.oldGoldPrice = 900
        rule.newFeeMode = .fixed; rule.newFeeRate = 200
        let result = try PricingEngine.calculate(QuoteInput(), rule: rule)
        XCTAssertEqual(result.receipt, Decimal(string: "545.60"))
    }
    func testSaleIgnoresOldGold() throws {
        var input = QuoteInput(); input.kind = .byWeight
        XCTAssertEqual(try PricingEngine.calculate(input, rule: PricingRule()).receipt, Decimal(string: "3225.6"))
    }
    func testFixedPriceDoesNotDoubleChargeLabor() throws {
        var input = QuoteInput(); input.kind = .fixedPrice; input.fixedPrice = 3000; input.discount = 10
        let result = try PricingEngine.calculate(input, rule: PricingRule())
        XCTAssertEqual(result.receipt, 2990); XCTAssertEqual(result.newFee, 0)
    }
    func testNegativeValuesAndRefundNeedExplicitRules() {
        var input = QuoteInput(); input.newWeight = -1
        XCTAssertThrowsError(try PricingEngine.calculate(input, rule: PricingRule()))
        input = QuoteInput(); input.oldWeight = 10
        XCTAssertThrowsError(try PricingEngine.calculate(input, rule: PricingRule()))
    }
    func testPerItemFee() throws {
        var rule = PricingRule(); rule.newFeeMode = .perItem; rule.newFeeRate = 100
        var input = QuoteInput(); input.kind = .byWeight; input.quantity = 2
        XCTAssertEqual(try PricingEngine.calculate(input, rule: rule).newFee, 200)
    }
    func testCommissionUnconfiguredDiffersFromZero() throws {
        var rule = PricingRule()
        XCTAssertNil(try PricingEngine.calculate(QuoteInput(), rule: rule).commission)
        rule.commission.enabled = true; rule.commission.terms = [CommissionTerm(rate: 0)]
        XCTAssertEqual(try PricingEngine.calculate(QuoteInput(), rule: rule).commission, 0)
    }
    func testCombinedCommissionAndCategoryOverride() throws {
        var rule = PricingRule(); rule.commission.enabled = true
        rule.commission.terms = [CommissionTerm(basis: .newWeight, rate: 2), CommissionTerm(basis: .newFee, rate: 5)]
        XCTAssertEqual(try PricingEngine.calculate(QuoteInput(), rule: rule).commission, Decimal(string: "20.80"))
        rule.commission.categoryOverrides["黄金首饰"] = [CommissionTerm(basis: .perOrder, rate: 10)]
        XCTAssertEqual(try PricingEngine.calculate(QuoteInput(), rule: rule).commission, 10)
    }
    func testDraftNeverUploads() throws {
        let actor = member()
        let order = Order(storeID: storeID, authorID: actor.id, authorName: actor.name, input: QuoteInput(), rule: PricingRule())
        XCTAssertFalse(order.isUploadable); XCTAssertFalse(order.needsSync)
        XCTAssertThrowsError(try ReplicaMerger.merge([order], into: [], sender: actor))
    }
    func testCompletedOrderQueuesUntilExactAcknowledgment() throws {
        let actor = member(), order = try completed(actor)
        XCTAssertTrue(order.needsSync)
        let wrong = [ReceiptAcknowledgment(orderID: order.id, revision: 2)]
        XCTAssertTrue(ReplicaMerger.apply(wrong, to: [order], storeID: storeID, authorID: actor.id)[0].needsSync)
        let ack = [ReceiptAcknowledgment(orderID: order.id, revision: 1)]
        XCTAssertFalse(ReplicaMerger.apply(ack, to: [order], storeID: storeID, authorID: actor.id)[0].needsSync)
    }
    func testReplicaImportIsIdempotent() throws {
        let actor = member(), order = try completed(actor)
        let first = try ReplicaMerger.merge([order], into: [], sender: actor)
        let second = try ReplicaMerger.merge([order], into: first.orders, sender: actor)
        XCTAssertEqual(second.orders.count, 1); XCTAssertEqual(second.orders[0].netReceipt, Decimal(string: "579.6"))
    }
    func testOtherStoresAndEmployeesCannotBeImported() throws {
        let actor = member(), order = try completed(actor)
        var wrongStore = order; wrongStore.storeID = UUID()
        XCTAssertThrowsError(try ReplicaMerger.merge([wrongStore], into: [], sender: actor))
        XCTAssertThrowsError(try ReplicaMerger.merge([order], into: [], sender: member()))
        var inactive = actor; inactive.active = false
        XCTAssertThrowsError(try ReplicaMerger.merge([order], into: [], sender: inactive))
    }
    func testSameRevisionConflictDoesNotOverwrite() throws {
        let actor = member(), order = try completed(actor)
        var altered = order; altered.input.note = "changed"
        XCTAssertThrowsError(try ReplicaMerger.merge([altered], into: [order], sender: actor))
    }
    func testBadAmountsRejectEntireBatch() throws {
        let actor = member(), good = try completed(actor)
        var bad = try completed(actor); bad.calculation?.receipt = 1
        XCTAssertThrowsError(try ReplicaMerger.merge([good, bad], into: [], sender: actor))
    }
    func testCorrectionsReplaceReplicaWithoutDoubleCounting() throws {
        let actor = member(), original = try completed(actor)
        var input = original.input; input.discount = 10
        let corrected = try OrderActions.correct(original, input: input, rule: original.rule, reason: "优惠调整", actor: actor)
        let result = try ReplicaMerger.merge([corrected], into: [original], sender: actor)
        XCTAssertEqual(result.orders.count, 1); XCTAssertEqual(result.orders[0].revision, 2)
        XCTAssertEqual(result.orders[0].netReceipt, Decimal(string: "569.6"))
        XCTAssertEqual(result.orders[0].history[0].calculation?.receipt, Decimal(string: "579.6"))
    }
    func testVoidAndReturnReverseTotalsAndCommission() throws {
        let actor = member(); var rule = PricingRule()
        rule.commission.enabled = true; rule.commission.terms = [CommissionTerm(rate: 2)]
        let order = try completed(actor, rule: rule)
        for state in [OrderState.voided, .returned] {
            let result = try OrderActions.reverse(order, to: state, reason: "测试", actor: actor)
            XCTAssertEqual(result.netReceipt, 0); XCTAssertEqual(result.netWeight, 0); XCTAssertEqual(result.netCommission, 0)
            XCTAssertEqual(result.calculation?.receipt, Decimal(string: "579.6")); XCTAssertTrue(result.needsSync)
        }
    }
    func testOlderBackupCannotOverwriteOrAcknowledgeNewerReplica() throws {
        let actor = member(), original = try completed(actor)
        var input = original.input; input.discount = 1
        let corrected = try OrderActions.correct(original, input: input, rule: original.rule, reason: "调整", actor: actor)
        XCTAssertThrowsError(try ReplicaMerger.merge([original], into: [corrected], sender: actor))
    }
    func testPriceAndCommissionSnapshotsStayUnchanged() throws {
        let actor = member(); var rule = PricingRule(); let order = try completed(actor, rule: rule)
        rule.goldPrice = 1000; rule.commission.enabled = true; rule.commission.terms = [CommissionTerm(rate: 9)]
        XCTAssertEqual(order.rule.goldPrice, 918); XCTAssertNil(order.calculation?.commission)
    }
    func testPermissionsApplyToCompletionAndCorrection() throws {
        let actor = member(), order = try completed(actor)
        XCTAssertThrowsError(try OrderActions.correct(order, input: order.input, rule: order.rule, reason: "x", actor: member()))
        XCTAssertThrowsError(try OrderActions.reverse(order, to: .returned, reason: "", actor: actor))
        XCTAssertThrowsError(try OrderActions.complete(order, actor: actor))
    }
    func testScheduleSeparatesStoresAndDaysAndDoesNotConsumeOfflineTrigger() {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 10))!
        var schedule = SyncSchedule()
        XCTAssertFalse(schedule.shouldTrigger(store: storeID, reachable: false, now: date, closingHour: 21, closingMinute: 30, calendar: calendar))
        XCTAssertTrue(schedule.shouldTrigger(store: storeID, reachable: true, now: date, closingHour: 21, closingMinute: 30, calendar: calendar))
        XCTAssertFalse(schedule.shouldTrigger(store: storeID, reachable: true, now: date, closingHour: 21, closingMinute: 30, calendar: calendar))
        XCTAssertTrue(schedule.shouldTrigger(store: UUID(), reachable: true, now: date, closingHour: 21, closingMinute: 30, calendar: calendar))
        XCTAssertTrue(schedule.shouldTrigger(store: storeID, reachable: true, now: date.addingTimeInterval(12 * 3600), closingHour: 21, closingMinute: 30, calendar: calendar))
        XCTAssertFalse(schedule.shouldTrigger(store: storeID, reachable: true, now: date.addingTimeInterval(13 * 3600), closingHour: 21, closingMinute: 30, calendar: calendar))
        XCTAssertTrue(schedule.shouldTrigger(store: storeID, reachable: true, now: date.addingTimeInterval(24 * 3600), closingHour: 21, closingMinute: 30, calendar: calendar))
    }
    func testCodableRoundTripRetainsDecimalAndSnapshots() throws {
        let order = try completed(member())
        XCTAssertEqual(try JSONDecoder().decode(Order.self, from: JSONEncoder().encode(order)), order)
    }
}
