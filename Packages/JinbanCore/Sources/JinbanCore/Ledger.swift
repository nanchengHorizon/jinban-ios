import Foundation

public enum OrderActions {
    public static func complete(_ order: Order, actor: Membership, date: Date = Date()) throws -> Order {
        guard actor.active, actor.storeID == order.storeID, actor.id == order.authorID else { throw BusinessError.forbidden }
        guard order.state == .draft else { throw BusinessError.conflict("此单已经完结，请使用更正操作。") }
        var result = order
        result.calculation = try PricingEngine.calculate(order.input, rule: order.rule)
        result.state = .completed; result.completedAt = date; result.updatedAt = date
        result.audit.append(AuditEvent(date: date, actorID: actor.id, action: "完结"))
        return result
    }
    public static func correct(_ order: Order, input: QuoteInput, rule: PricingRule, reason: String, actor: Membership, date: Date = Date()) throws -> Order {
        guard actor.active, actor.storeID == order.storeID, actor.id == order.authorID else { throw BusinessError.forbidden }
        guard order.state == .completed, !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw BusinessError.invalid("仅已完结订单可更正，且必须填写原因。") }
        var result = order
        result.history.append(OrderRevision(revision: order.revision, input: order.input, rule: order.rule, calculation: order.calculation, state: order.state, updatedAt: order.updatedAt))
        result.input = input; result.rule = rule
        result.calculation = try PricingEngine.calculate(input, rule: rule)
        result.revision += 1; result.updatedAt = date
        result.audit.append(AuditEvent(date: date, actorID: actor.id, action: "更正", reason: reason))
        return result
    }
    public static func reverse(_ order: Order, to state: OrderState, reason: String, actor: Membership, date: Date = Date()) throws -> Order {
        guard actor.active, actor.storeID == order.storeID, actor.id == order.authorID else { throw BusinessError.forbidden }
        guard order.state == .completed, [.voided, .returned].contains(state), !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw BusinessError.invalid("请填写原因；仅已完结单可作废或整单退货。") }
        var result = order
        result.history.append(OrderRevision(revision: order.revision, input: order.input, rule: order.rule, calculation: order.calculation, state: order.state, updatedAt: order.updatedAt))
        result.state = state; result.revision += 1; result.updatedAt = date
        result.audit.append(AuditEvent(date: date, actorID: actor.id, action: state == .voided ? "作废" : "整单退货", reason: reason))
        return result
    }
}

public struct ReceiptAcknowledgment: Codable, Equatable, Sendable {
    public var orderID: UUID
    public var revision: Int
    public init(orderID: UUID, revision: Int) { self.orderID = orderID; self.revision = revision }
}

public enum ReplicaMerger {
    /// Call only after authenticating the transport message against the enrolled employee key.
    /// Persist the returned replicas atomically before sending the acknowledgments.
    public static func merge(_ incoming: [Order], into replicas: [Order], sender: Membership, date: Date = Date()) throws -> (orders: [Order], acknowledgments: [ReceiptAcknowledgment]) {
        guard sender.active, sender.role == .salesperson, incoming.count <= 25 else { throw BusinessError.forbidden }
        var result = replicas
        var acknowledgments: [ReceiptAcknowledgment] = []
        for original in incoming {
            guard original.storeID == sender.storeID, original.authorID == sender.id, original.isUploadable,
                  original.revision > 0, original.authorName == sender.name else { throw BusinessError.forbidden }
            let expected = try PricingEngine.calculate(original.input, rule: original.rule)
            guard original.calculation == expected else { throw BusinessError.invalid("收到订单计算明细不一致，已拒绝整批接收。") }
            var item = original
            item.receivedAt = date; item.acknowledgedRevision = 0
            if let index = result.firstIndex(where: { $0.id == item.id }) {
                let previous = result[index]
                guard previous.storeID == item.storeID, previous.authorID == item.authorID else { throw BusinessError.forbidden }
                if previous.revision == item.revision {
                    var comparable = previous
                    comparable.receivedAt = item.receivedAt; comparable.acknowledgedRevision = 0
                    guard comparable == item else { throw BusinessError.conflict("同一订单版本的内容冲突，已保留原副本。") }
                } else if previous.revision < item.revision {
                    guard item.history.contains(where: { $0.revision == previous.revision && $0.calculation == previous.calculation && $0.state == previous.state && $0.input == previous.input && $0.rule == previous.rule }) else {
                        throw BusinessError.conflict("更正记录缺少原版本，已保留原副本。")
                    }
                    result[index] = item
                } else { throw BusinessError.conflict("店长副本已有更新版本，请先核对换机或备份恢复记录。") }
            } else { result.append(item) }
            acknowledgments.append(ReceiptAcknowledgment(orderID: item.id, revision: item.revision))
        }
        return (result, acknowledgments)
    }
    public static func apply(_ acknowledgments: [ReceiptAcknowledgment], to orders: [Order], storeID: UUID, authorID: UUID) -> [Order] {
        orders.map { original in
            var result = original
            if original.storeID == storeID, original.authorID == authorID, original.isUploadable,
               acknowledgments.contains(where: { $0.orderID == original.id && $0.revision == original.revision }) {
                result.acknowledgedRevision = original.revision
            }
            return result
        }
    }
}

public struct SyncSchedule: Codable, Equatable, Sendable {
    public var firstConnectionDay: [UUID: String] = [:]
    public var closingDay: [UUID: String] = [:]
    public init() {}
    public mutating func shouldTrigger(store: UUID, reachable: Bool, now: Date, closingHour: Int, closingMinute: Int, calendar: Calendar = .current) -> Bool {
        guard reachable else { return false }
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: now)
        let day = "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
        var trigger = false
        if firstConnectionDay[store] != day { firstConnectionDay[store] = day; trigger = true }
        if (parts.hour ?? 0) * 60 + (parts.minute ?? 0) >= closingHour * 60 + closingMinute, closingDay[store] != day {
            closingDay[store] = day; trigger = true
        }
        return trigger
    }
}
