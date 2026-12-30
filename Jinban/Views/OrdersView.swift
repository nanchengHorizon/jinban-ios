import SwiftUI
import JinbanCore

struct OrderRow: View {
    var order: Order
    var replica = false
    var body: some View {
        PaperCard {
            HStack { Text(order.input.product).font(.subheadline.bold()); Spacer(); Text(order.calculation.map { "¥" + $0.receipt.yuan } ?? "草稿").monospacedDigit() }
            HStack { Text("\(order.input.customerName.isEmpty ? "散客" : order.input.customerName) · \(order.authorName)"); Spacer(); Text(status).foregroundStyle(order.needsSync && !replica ? Theme.gold : Theme.green) }.font(.caption2)
            Text("\(order.input.kind.title) · \(order.input.newWeight.plain)g · \(order.updatedAt.shortDate)").font(.caption2).foregroundStyle(.secondary)
        }
    }
    private var status: String { if replica { return order.state == .completed ? "已接收" : order.state.label }; return order.state == .draft ? "本地草稿" : order.needsSync ? order.state.label + " · 待同步" : order.state.label + " · 已同步" }
}

struct OrdersView: View {
    @Environment(AppModel.self) private var model
    var open: (AppSheet) -> Void
    @State private var filter = "all"
    @State private var search = ""
    private var filtered: [Order] {
        model.visibleOrders.filter { order in
            (filter == "all" || filter == "draft" && order.state == .draft || filter == "complete" && order.state != .draft) &&
            (search.isEmpty || order.input.product.localizedCaseInsensitiveContains(search) || order.input.customerName.localizedCaseInsensitiveContains(search) || order.authorName.localizedCaseInsensitiveContains(search))
        }
    }
    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Picker("订单状态", selection: $filter) { Text("全部").tag("all"); Text("已完结").tag("complete"); if !model.isManager { Text("草稿").tag("draft") } }.pickerStyle(.segmented)
                if filtered.isEmpty { ContentUnavailableView("暂无对应单据", systemImage: "doc.text") }
                ForEach(filtered) { order in
                    NavigationLink { OrderDetailView(orderID: order.id, replica: !model.state.orders.contains(where: { $0.id == order.id }), open: open) } label: { OrderRow(order: order, replica: !model.state.orders.contains(where: { $0.id == order.id })) }.buttonStyle(.plain)
                }
            }.padding(20)
        }.paperBackground().searchable(text: $search, prompt: "客户、商品或销售人员")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { if model.currentMember?.active == true { Button { open(.quote(nil)) } label: { Image(systemName: "plus") }.accessibilityLabel("新建报价") } } }
    }
}

struct OrderDetailView: View {
    @Environment(AppModel.self) private var model
    var orderID: UUID
    var replica: Bool
    var open: (AppSheet) -> Void
    @State private var reverseAction: OrderState?
    @State private var reason = ""
    @State private var showingReverse = false
    private var order: Order? { (replica ? model.state.replicas : model.state.orders).first { $0.id == orderID } }
    var body: some View {
        Group {
            if let order {
                List {
                    Section { OrderRow(order: order, replica: replica).listRowInsets(EdgeInsets()).listRowBackground(Color.clear) }
                    Section("单据信息") {
                        LabeledContent("归属", value: order.authorName)
                        LabeledContent("客户", value: order.input.customerName.isEmpty ? "散客" : order.input.customerName)
                        if !order.input.customerPhone.isEmpty { LabeledContent("电话", value: order.input.customerPhone) }
                        LabeledContent("规则版本", value: String(order.rule.version))
                        LabeledContent("订单版本", value: String(order.revision))
                        if let date = order.receivedAt { LabeledContent("接收时间", value: date.shortDate) }
                        if !order.input.note.isEmpty { Text(order.input.note) }
                    }
                    if let amount = order.calculation {
                        Section("原单计算快照") {
                            MoneyRow(title: "新品金额", amount: amount.newMetal + amount.newFee)
                            MoneyRow(title: "旧金费用", amount: amount.oldFee)
                            MoneyRow(title: "旧金抵扣", amount: amount.oldCredit)
                            MoneyRow(title: "优惠", amount: amount.discount)
                            MoneyRow(title: "实收", amount: amount.receipt)
                            LabeledContent("原单提成", value: amount.commission.map { "¥" + $0.yuan } ?? "未配置")
                            if order.state == .voided || order.state == .returned { Text("本单已冲回，当前实收、新品克重和提成净额为 0，原明细仍保留。").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                    if !order.audit.isEmpty { Section("操作记录") { ForEach(order.audit) { event in VStack(alignment: .leading, spacing: 6) { Text(event.action); Text(event.date.shortDate).font(.caption).foregroundStyle(.secondary); if !event.reason.isEmpty { Text(event.reason).font(.caption) } } } } }
                    if !order.history.isEmpty { Section("历史版本") { ForEach(order.history, id: \.revision) { revision in LabeledContent("版本 \(revision.revision) · \(revision.state.label)", value: revision.calculation.map { "¥" + $0.receipt.yuan } ?? "草稿") } } }
                    if !replica, model.currentMember?.active == true {
                        Section {
                            if order.state == .draft || order.state == .completed { Button(order.state == .draft ? "继续编辑草稿" : "更正订单") { open(.quote(order)) } }
                            if order.state == .completed {
                                Button("作废订单", role: .destructive) { reverseAction = .voided; showingReverse = true }
                                Button("整单退货", role: .destructive) { reverseAction = .returned; showingReverse = true }
                            }
                        }
                    }
                }.paperBackground()
            } else { ContentUnavailableView("找不到订单", systemImage: "doc.questionmark") }
        }.navigationTitle("订单详情").navigationBarTitleDisplayMode(.inline)
            .alert(reverseAction == .returned ? "整单退货" : "作废订单", isPresented: $showingReverse) {
                TextField("请填写原因", text: $reason)
                Button("取消", role: .cancel) { reason = "" }
                Button("确认并同步更正", role: .destructive) {
                    guard let order, let reverseAction else { return }
                    do { try model.reverseOrder(order, state: reverseAction, reason: reason); reason = "" } catch { model.report(error) }
                }
            } message: { Text("原单和原因会保留，统计净额冲回；此处登记业务记录，不会操作银行卡或支付退款。") }
    }
}
