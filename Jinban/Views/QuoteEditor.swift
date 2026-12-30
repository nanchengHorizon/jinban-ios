import SwiftUI
import UIKit
import JinbanCore

struct SharePayload: Identifiable { let id = UUID(); var items: [Any] }
struct ActivitySheet: UIViewControllerRepresentable {
    var items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct QuoteEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var existing: Order?
    @State private var input = QuoteInput()
    @State private var rule = PricingRule()
    @State private var newWeight = "3.2"
    @State private var oldWeight = "3"
    @State private var gold = "918"
    @State private var oldGold = "918"
    @State private var newFee = "90"
    @State private var oldFee = "36"
    @State private var fixedPrice = "0"
    @State private var discount = "0"
    @State private var reason = ""
    @State private var error: String?
    @State private var loaded = false
    @State private var confirming = false
    @State private var share: SharePayload?
    private var editingCompleted: Bool { existing != nil && existing?.state != .draft }
    private var result: Result<Calculation, Error> { Result { let (i, r) = try parsed(); return try PricingEngine.calculate(i, rule: r) } }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("计价方式", selection: $input.kind) { ForEach(SaleKind.allCases, id: \.self) { Text($0.title).tag($0) } }.pickerStyle(.segmented)
                    Text("\(model.currentStore?.name ?? "") · \(model.currentMember?.name ?? "")").font(.caption).foregroundStyle(.secondary)
                }
                Section("客户与商品") {
                    if !model.customers.isEmpty {
                        Menu("选择已有客户") { ForEach(model.customers) { customer in Button(customer.name) { input.customerName = customer.name; input.customerPhone = customer.phone } } }
                    }
                    TextField("客户称呼（选填）", text: $input.customerName)
                    TextField("客户电话（选填）", text: $input.customerPhone).keyboardType(.phonePad)
                    if !model.products.isEmpty {
                        Menu("选择商品") { ForEach(model.products) { product in Button(product.name) { input.product = product.name; input.category = product.category; newWeight = product.weight.plain } } }
                    }
                    TextField("商品名称", text: $input.product)
                    TextField("商品类别", text: $input.category)
                }
                if input.kind == .exchange {
                    Section("旧金信息") {
                        number("旧金克重", text: $oldWeight, unit: "克")
                        Picker("旧金费用", selection: $rule.oldFeeMode) { ForEach(FeeMode.allCases, id: \.self) { Text($0.title).tag($0) } }
                        if rule.oldFeeMode != .none { number("折旧费参数", text: $oldFee, unit: rule.oldFeeMode == .perGram ? "元/克" : "元") }
                        Toggle("新旧金使用相同金价", isOn: $rule.sameExchangePrice)
                        if !rule.sameExchangePrice { number("旧金抵扣单价", text: $oldGold, unit: "元/克") }
                    }
                }
                Section("新品信息") {
                    number("新品克重", text: $newWeight, unit: "克")
                    Stepper("数量 \(input.quantity) 件", value: $input.quantity, in: 1...100)
                    if input.kind == .fixedPrice { number("一口价（含工费）", text: $fixedPrice, unit: "元") }
                    else {
                        number("门店金价", text: $gold, unit: "元/克")
                        Picker("新品工费", selection: $rule.newFeeMode) { ForEach(FeeMode.allCases, id: \.self) { Text($0.title).tag($0) } }
                        if rule.newFeeMode != .none { number("工费参数", text: $newFee, unit: rule.newFeeMode == .perGram ? "元/克" : "元") }
                    }
                    number("本单优惠", text: $discount, unit: "元")
                    TextField("备注", text: $input.note, axis: .vertical).lineLimit(2...4)
                }
                Section("计算明细") {
                    switch result {
                    case .success(let amount):
                        VStack(alignment: .leading, spacing: 8) {
                            Text(input.kind == .exchange ? "本单应补差价" : "本单应收金额").font(.caption).foregroundStyle(.secondary)
                            Text("¥" + amount.receipt.yuan).font(.system(size: 36, weight: .medium, design: .serif)).foregroundStyle(Theme.green).accessibilityIdentifier("quoteTotal")
                        }.padding(.vertical, 7)
                        MoneyRow(title: "新品金额（含工费）", amount: amount.newMetal + amount.newFee)
                        if input.kind == .exchange { MoneyRow(title: "＋ 旧金费用", amount: amount.oldFee); MoneyRow(title: "－ 旧金抵扣", amount: amount.oldCredit) }
                        MoneyRow(title: "－ 优惠", amount: amount.discount)
                        MoneyRow(title: "其中：新品工费", amount: amount.newFee)
                        HStack { Text("预计提成").foregroundStyle(.secondary); Spacer(); Text(amount.commission.map { "¥" + $0.yuan } ?? "规则未配置") }.font(.subheadline)
                    case .failure(let error): Text(error.localizedDescription).font(.caption).foregroundStyle(.red)
                    }
                }
                if editingCompleted { Section("更正原因（必填）") { TextField("说明更正原因", text: $reason, axis: .vertical) } }
                if let error { Section { Text(error).foregroundStyle(.red).font(.caption) } }
                Section {
                    Button(editingCompleted ? "确认更正并完结" : "确认成交并完结") { confirming = true }.disabled(!canComplete).accessibilityIdentifier("completeOrder")
                    if !editingCompleted { Button("保存本地草稿") { save(complete: false) }.accessibilityIdentifier("saveDraft") }
                    Button("生成客户报价卡") { generateShare() }.disabled(!canCalculate)
                } footer: { Text("草稿只保存在本机。完结后才进入同步队列，店长自动接收。规则快照随单保存，后续调整不自动改历史单。") }
            }
            .paperBackground().navigationTitle(editingCompleted ? "更正订单" : "新建报价")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
            .confirmationDialog("确认已成交并完结此单？", isPresented: $confirming, titleVisibility: .visible) {
                Button("完结本单") { save(complete: true) }.accessibilityIdentifier("confirmComplete")
            } message: { Text("本单进入待同步队列，连接可用时自动同步至店长手机。") }
            .sheet(item: $share) { ActivitySheet(items: $0.items) }
            .onAppear(perform: load)
        }
    }
    private var canCalculate: Bool { if case .success = result { return true }; return false }
    private var canComplete: Bool { canCalculate && model.currentMember?.active == true && (!editingCompleted || !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
    private func number(_ title: String, text: Binding<String>, unit: String) -> some View {
        HStack { Text(title); Spacer(); TextField(title, text: text).multilineTextAlignment(.trailing).keyboardType(.decimalPad).frame(maxWidth: 130).accessibilityLabel(title); Text(unit).font(.caption).foregroundStyle(.secondary) }
    }
    private func load() {
        guard !loaded else { return }; loaded = true
        input = existing?.input ?? QuoteInput(); rule = existing?.rule ?? model.currentStore?.pricing ?? PricingRule()
        newWeight = input.newWeight.plain; oldWeight = input.oldWeight.plain; fixedPrice = input.fixedPrice.plain; discount = input.discount.plain
        gold = rule.goldPrice.plain; oldGold = rule.oldGoldPrice.plain; newFee = rule.newFeeRate.plain; oldFee = rule.oldFeeRate.plain
    }
    private func parsed() throws -> (QuoteInput, PricingRule) {
        var i = input, r = rule
        i.newWeight = try Decimal.parse(newWeight); i.oldWeight = try Decimal.parse(oldWeight)
        i.fixedPrice = try Decimal.parse(fixedPrice, places: 2); i.discount = try Decimal.parse(discount, places: 2)
        r.goldPrice = try Decimal.parse(gold, places: 2); r.oldGoldPrice = try Decimal.parse(oldGold, places: 2)
        r.newFeeRate = try Decimal.parse(newFee, places: 2); r.oldFeeRate = try Decimal.parse(oldFee, places: 2)
        guard i.product.count <= 120, i.customerName.count <= 80, i.customerPhone.count <= 40, i.note.count <= 2000 else { throw BusinessError.invalid("商品、客户或备注内容过长。") }
        return (i, r)
    }
    private func save(complete: Bool) {
        do { let (input, rule) = try parsed(); try model.saveOrder(input: input, rule: rule, existing: existing, complete: complete, reason: reason); dismiss() }
        catch { self.error = error.localizedDescription }
    }
    @MainActor private func generateShare() {
        do {
            let (i, r) = try parsed(), calculation = try PricingEngine.calculate(i, rule: r)
            let renderer = ImageRenderer(content: QuoteShareCard(store: model.currentStore?.name ?? "", employee: model.currentMember?.name ?? "", input: i, calculation: calculation).frame(width: 370).padding().background(Theme.paper))
            renderer.scale = 3
            guard let image = renderer.uiImage else { throw BusinessError.invalid("报价卡生成失败。") }
            share = SharePayload(items: [image])
        } catch { self.error = error.localizedDescription }
    }
}

struct QuoteShareCard: View {
    var store: String
    var employee: String
    var input: QuoteInput
    var calculation: Calculation
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack { Image(systemName: "circle.hexagongrid").foregroundStyle(Theme.gold); Text(store).font(.headline); Spacer(); Text("客户报价单").font(.caption) }
            Divider()
            Text(input.product).font(.system(.title2, design: .serif))
            Text("\(input.kind.title) · 新品 \(input.newWeight.plain) 克").font(.subheadline).foregroundStyle(.secondary)
            MoneyRow(title: "新品金额（含工费）", amount: calculation.newMetal + calculation.newFee)
            if input.kind == .exchange { MoneyRow(title: "旧金费用", amount: calculation.oldFee); MoneyRow(title: "旧金抵扣", amount: calculation.oldCredit) }
            MoneyRow(title: "本单优惠", amount: calculation.discount)
            Divider()
            Text(input.kind == .exchange ? "应补差价" : "报价金额").font(.caption)
            Text("¥" + calculation.receipt.yuan).font(.system(size: 38, weight: .medium, design: .serif)).foregroundStyle(Theme.green)
            Text("销售：\(employee)\n报价时间：\(Date().shortDate)\n报价仅供参考，成交价格以双方最终确认为准。").font(.caption2).foregroundStyle(.secondary).lineSpacing(6)
        }.padding(20).background(.white, in: RoundedRectangle(cornerRadius: 20)).foregroundStyle(Theme.ink)
    }
}
