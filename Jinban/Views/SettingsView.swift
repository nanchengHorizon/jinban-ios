import SwiftUI
import JinbanCore

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    var open: (AppSheet) -> Void
    var importFile: () -> Void
    private var knownCommission: Decimal { model.ownOrders.reduce(Decimal.zero) { $0 + ($1.netCommission ?? 0) } }
    var body: some View {
        List {
            Section {
                Label(model.currentMember?.name ?? model.state.displayName, systemImage: "person.crop.circle")
                LabeledContent("身份", value: model.isManager ? "店长" : "销售人员")
                LabeledContent("当前店铺", value: model.currentStore?.name ?? "")
                LabeledContent("授权状态", value: model.currentMember?.active == true ? "有效" : "待核验 / 已停用")
            }
            if !model.isManager {
                Section("个人提成") {
                    LabeledContent("已配置订单提成净额", value: "¥" + knownCommission.yuan)
                    Text("\(model.ownOrders.filter { $0.isUploadable && $0.calculation?.commission == nil }.count) 单尚无提成规则快照；新配置不会自动补算历史单。").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("店铺协作") {
                if model.isManager {
                    Button { open(.rules) } label: { Label("计价、提成与下班时间", systemImage: "slider.horizontal.3") }
                    Button { open(.inviteEmployee) } label: { Label("邀请员工", systemImage: "person.badge.plus") }
                }
                Button { open(.sync) } label: { Label("同步中心", systemImage: "arrow.triangle.2.circlepath") }
                Button { Task { await model.scheduleClosingReminders(requestPermission: true) } } label: { Label("开启下班检查提醒", systemImage: "bell.badge") }
                Text("后台不保证准点同步。提醒到达后打开应用，会补检查已完结订单。").font(.caption).foregroundStyle(.secondary)
            }
            Section("本地数据") {
                Button { open(.backup(nil)) } label: { Label("创建加密备份", systemImage: "lock.doc") }
                Button(action: importFile) { Label("导入邀请或恢复备份", systemImage: "square.and.arrow.down") }
                if let date = model.state.lastBackup { LabeledContent("最近生成备份", value: date.shortDate) }
                Text("应用数据不接入云端业务服务器。同步副本与备份分别保存；请自行妥善保管备份密码。").font(.caption).foregroundStyle(.secondary)
            }
            Section { LabeledContent("版本", value: "0.1.0 · 开发版"); Text("金伴为暂定名称。首次使用前请配置实际金价和业务规则。").font(.caption).foregroundStyle(.secondary) }
        }.paperBackground()
    }
}

struct RulesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var rule = PricingRule()
    @State private var category = ""
    @State private var error: String?
    @State private var loaded = false
    var body: some View {
        NavigationStack {
            Form {
                Section("门店金价与工费") {
                    amount("销售金价 / 克", value: $rule.goldPrice)
                    Toggle("换款新旧金同价", isOn: $rule.sameExchangePrice)
                    if !rule.sameExchangePrice { amount("旧金抵扣单价 / 克", value: $rule.oldGoldPrice) }
                    Picker("新品工费方式", selection: $rule.newFeeMode) { ForEach(FeeMode.allCases, id: \.self) { Text($0.title).tag($0) } }
                    amount("新品工费参数", value: $rule.newFeeRate)
                    Picker("旧金费用方式", selection: $rule.oldFeeMode) { ForEach(FeeMode.allCases, id: \.self) { Text($0.title).tag($0) } }
                    amount("旧金费用参数", value: $rule.oldFeeRate)
                    Text("金额最终保留两位小数，按四舍五入处理；本单优惠单独列示。按件旧金费用暂按 1 件计算。").font(.caption).foregroundStyle(.secondary)
                }
                Section("提成配置") {
                    Toggle("启用提成计算", isOn: $rule.commission.enabled)
                    if rule.commission.enabled { CommissionTermsEditor(terms: $rule.commission.terms) }
                    Text("可添加多条规则叠加。金额比例填写百分数，例如 5 表示 5%。未启用时显示“未配置”，开单与同步照常。").font(.caption).foregroundStyle(.secondary)
                }
                if rule.commission.enabled {
                    ForEach(rule.commission.categoryOverrides.keys.sorted(), id: \.self) { key in
                        Section("类别提成：" + key) {
                            CommissionTermsEditor(terms: Binding(get: { rule.commission.categoryOverrides[key] ?? [] }, set: { rule.commission.categoryOverrides[key] = $0 }))
                            Button("移除此类别覆盖", role: .destructive) { rule.commission.categoryOverrides.removeValue(forKey: key) }
                        }
                    }
                    Section("按商品类别覆盖") {
                        TextField("类别名称（与商品类别完全一致）", text: $category)
                        Button("添加类别规则") {
                            let name = category.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !name.isEmpty { rule.commission.categoryOverrides[name] = [CommissionTerm()]; category = "" }
                        }.disabled(category.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                Section("下班补同步") {
                    Stepper("小时：\(rule.closingHour)", value: $rule.closingHour, in: 0...23)
                    Stepper("分钟：\(rule.closingMinute)", value: $rule.closingMinute, in: 0...59)
                }
                if let error { Text(error).font(.caption).foregroundStyle(.red) }
                Section { Text("仅更新此后的开单默认值。历史订单的价格、工费、提成和计算明细保持原快照，更正时需明确选择新参数。").font(.caption).foregroundStyle(.secondary) }
            }.paperBackground().navigationTitle("计价与提成")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("保存") { do { try model.updateRules(rule); dismiss() } catch { self.error = error.localizedDescription } } }
                }
                .onAppear { if !loaded { rule = model.currentStore?.pricing ?? PricingRule(); loaded = true } }
        }
    }
    private func amount(_ title: String, value: Binding<Decimal>) -> some View { HStack { Text(title); Spacer(); TextField(title, value: value, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 110) } }
}

struct CommissionTermsEditor: View {
    @Binding var terms: [CommissionTerm]
    var body: some View {
        ForEach($terms) { $term in
            VStack(alignment: .leading, spacing: 10) {
                Picker("计算依据", selection: $term.basis) { ForEach(CommissionBasis.allCases, id: \.self) { Text($0.title).tag($0) } }
                HStack { Text("提成参数"); Spacer(); TextField("数值", value: $term.rate, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
            }.padding(.vertical, 5)
        }.onDelete { terms.remove(atOffsets: $0) }
        Button("添加一条提成规则") { terms.append(CommissionTerm()) }
    }
}

struct TeamView: View {
    @Environment(AppModel.self) private var model
    @State private var stopMember: Membership?
    @State private var confirmation = false
    private var staff: [Membership] { model.state.memberships.filter { $0.storeID == model.state.selectedStoreID && $0.role == .salesperson } }
    var body: some View {
        List {
            Section { Text("\(staff.count) 名员工 · 仅统计已接收副本").font(.caption).foregroundStyle(.secondary) }
            ForEach(staff) { member in
                let orders = model.state.replicas.filter { $0.storeID == member.storeID && $0.authorID == member.id }
                Section {
                    HStack { Label(member.name, systemImage: "person.crop.circle"); Spacer(); Text(member.active ? "有效" : "已停用").font(.caption).foregroundStyle(.secondary) }
                    LabeledContent("成交净额", value: "¥" + orders.reduce(Decimal.zero) { $0 + $1.netReceipt }.yuan)
                    LabeledContent("新品克重", value: orders.reduce(Decimal.zero) { $0 + $1.netWeight }.plain + " 克")
                    LabeledContent("已配置提成净额", value: "¥" + orders.reduce(Decimal.zero) { $0 + ($1.netCommission ?? 0) }.yuan)
                    LabeledContent("最近接收", value: orders.compactMap(\.receivedAt).max()?.shortDate ?? "尚无同步数据")
                    if member.active { Button("停用此员工", role: .destructive) { stopMember = member; confirmation = true } }
                }
            }
            if staff.isEmpty { ContentUnavailableView("尚无员工加入", systemImage: "person.2", description: Text("在设置中创建员工邀请，双方打开应用后自动完成入店核验。")) }
        }.paperBackground().confirmationDialog("停用员工身份？", isPresented: $confirmation, titleVisibility: .visible) {
            Button("停用", role: .destructive) { if let stopMember { do { try model.deactivate(stopMember) } catch { model.report(error) } } }
        } message: { Text("此店铺不再接收该员工新数据。离线手机需再次连接后才会获知停用，已有记录保留。") }
    }
}

struct SyncView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section("当前连接") {
                    Label(model.wifiAvailable ? "Wi-Fi 可用" : "等待 Wi-Fi", systemImage: "wifi")
                    Text(model.networkStatus).font(.subheadline)
                    LabeledContent("已核验连接", value: String(model.connectedCount))
                    if let id = model.state.selectedStoreID { LabeledContent("最近同步", value: model.state.lastSync[id]?.shortDate ?? "尚无记录") }
                    Button("检查并重试同步") { model.attemptSync() }
                }
                Section("待同步") {
                    LabeledContent("本机已完结待传", value: "\(model.pendingOrders.count) 单")
                    ForEach(model.pendingOrders) { order in OrderRow(order: order).listRowInsets(EdgeInsets()) }
                    if model.pendingOrders.isEmpty { Text("没有待传的已完结单。草稿不会传输。").font(.caption).foregroundStyle(.secondary) }
                }
                Section("自动触发") {
                    Label("每单完结后", systemImage: "checkmark.circle")
                    Label("每天首次连接本店设备", systemImage: "wifi")
                    Label("下班时间，及回到应用时补检查", systemImage: "clock")
                    Text("员工与店长需在店内可互通的 Wi-Fi 下打开应用并解锁。首次使用需允许局域网。后台不保证即时唤醒或准点执行。").font(.caption).foregroundStyle(.secondary)
                }
                Section { Text("店长自动接收。系统只在店长手机保存成功后回传设备回执；该回执不需要店长点击确认。重复传输按订单编号与版本去重。").font(.caption).foregroundStyle(.secondary) }
            }.paperBackground().navigationTitle("同步中心").toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }
}
