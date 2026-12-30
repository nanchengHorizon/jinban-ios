import SwiftUI
import UniformTypeIdentifiers
import JinbanCore

enum AppSheet: Identifiable {
    case createStore, scanner, invitation(SignedInvitation), inviteEmployee, rules, sync, quote(Order?), customer(Customer?), product, backup(URL?)
    var id: String {
        switch self {
        case .createStore: return "create-store"
        case .scanner: return "scanner"
        case .invitation: return "invitation"
        case .inviteEmployee: return "invite-employee"
        case .rules: return "rules"
        case .sync: return "sync"
        case .quote(let order): return "quote-" + (order?.id.uuidString ?? "new")
        case .customer(let customer): return "customer-" + (customer?.id.uuidString ?? "new")
        case .product: return "product"
        case .backup: return "backup"
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var sheet: AppSheet?
    @State private var importing = false
    @State private var showStores = false
    var body: some View {
        @Bindable var model = model
        Group {
            if let error = model.fatalStorageError {
                ContentUnavailableView {
                    Label("本机数据需要恢复", systemImage: "externaldrive.badge.exclamationmark")
                } description: { Text(error) } actions: { Button("选择加密备份") { importing = true } }
            } else if model.state.stores.isEmpty {
                onboarding
            } else if !model.isUnlocked {
                ContentUnavailableView {
                    Label("金伴已锁定", systemImage: "lock")
                } description: { Text("使用本机面容、指纹或设备密码解锁。") } actions: {
                    Button("解锁") { Task { await model.unlock() } }.primaryButton()
                }
            } else {
                tabs
            }
        }
        .foregroundStyle(Theme.ink)
        .background(Theme.paper)
        .sheet(item: $sheet) { destination in
            switch destination {
            case .createStore: CreateStoreView()
            case .scanner: ScanJoinView()
            case .invitation(let invitation): JoinReviewView(invitation: invitation)
            case .inviteEmployee: InviteEmployeeView()
            case .rules: RulesView()
            case .sync: SyncView()
            case .quote(let order): QuoteEditor(existing: order)
            case .customer(let customer): CustomerEditor(existing: customer)
            case .product: ProductEditor()
            case .backup(let url): BackupView(importedURL: url)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.jinbanInvitation, .jinbanBackup, .json], allowsMultipleSelection: false) { result in
            switch result { case .success(let urls): if let url = urls.first { model.importURL(url) }; case .failure(let error): model.report(error) }
        }
        .alert(item: $model.notice) { item in Alert(title: Text(item.title), message: Text(item.message), dismissButton: .default(Text("知道了"))) }
        .onChange(of: model.importedInvitation?.payload) { _, _ in
            if let invitation = model.importedInvitation { sheet = .invitation(invitation); model.importedInvitation = nil }
        }
        .onChange(of: model.importedBackupURL) { _, value in
            if let value { sheet = .backup(value); model.importedBackupURL = nil }
        }
        .onChange(of: IntentRoute.shared.requested) { _, _ in routeIntent() }
        .onChange(of: model.isUnlocked) { _, _ in routeIntent() }
    }
    private var onboarding: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 24) {
                Spacer()
                Image(systemName: "circle.hexagongrid").font(.system(size: 52, weight: .ultraLight)).foregroundStyle(Theme.gold)
                Text("金伴").font(.system(size: 42, weight: .regular, design: .serif))
                Text("清晰报价，从容成交。").font(.title3)
                Text("业务保存在本机。加入店铺后，已完结订单通过店内连接同步至店长手机。")
                    .font(.subheadline).foregroundStyle(.secondary).lineSpacing(5)
                Button("我是店长，创建店铺") { sheet = .createStore }.primaryButton()
                Button("我是员工，扫描店铺邀请") { sheet = .scanner }.buttonStyle(.bordered).controlSize(.large)
                Button("导入邀请或加密备份") { importing = true }.font(.subheadline)
                Spacer()
                Text("首次使用请先设置 iPhone 设备密码。\n店铺资料、金价与提成由店长维护。")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(30).frame(maxWidth: .infinity, alignment: .leading).background(Theme.paper)
        }
    }
    private var tabs: some View {
        @Bindable var model = model
        return TabView(selection: $model.selectedTab) {
            navigation(title: "工作台") { HomeView(open: { sheet = $0 }) }.tabItem { Label("工作台", systemImage: "house") }.tag(0)
            navigation(title: model.isManager ? "门店单据" : "我的单据") { OrdersView(open: { sheet = $0 }) }.tabItem { Label("单据", systemImage: "list.bullet.rectangle") }.tag(1)
            navigation(title: model.isManager ? "门店伙伴" : "客户与商品") {
                if model.isManager { TeamView() } else { CustomersProductsView(open: { sheet = $0 }) }
            }.tabItem { Label(model.isManager ? "团队" : "客户", systemImage: "person.2") }.tag(2)
            navigation(title: model.isManager ? "店铺设置" : "我的工作台") { SettingsView(open: { sheet = $0 }, importFile: { importing = true }) }.tabItem { Label(model.isManager ? "设置" : "我的", systemImage: model.isManager ? "slider.horizontal.3" : "person") }.tag(3)
        }
    }
    private func navigation<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        NavigationStack {
            content()
                .navigationTitle(title)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Menu {
                            ForEach(model.state.stores) { store in Button(store.name) { do { try model.selectStore(store) } catch { model.report(error) } } }
                            Button("创建新店铺") { sheet = .createStore }
                            Button("扫描加入其他店铺") { sheet = .scanner }
                        } label: { Label(model.currentStore?.name ?? "选择店铺", systemImage: "building.2") }
                    }
                    ToolbarItem(placement: .topBarTrailing) { Text(model.currentMember?.name ?? "").font(.caption).foregroundStyle(.secondary) }
                }
        }
    }
    private func routeIntent() {
        guard model.isUnlocked, model.currentStore != nil, let request = IntentRoute.shared.requested else { return }
        IntentRoute.shared.requested = nil
        sheet = request == "quote" ? .quote(nil) : .sync
    }
}

struct CreateStoreView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var person = ""
    @State private var error: String?
    var body: some View {
        NavigationStack {
            Form {
                Section("店铺与本人身份") {
                    TextField("店铺名称", text: $name).accessibilityIdentifier("storeName")
                    TextField("你的姓名", text: $person).accessibilityIdentifier("managerName")
                }
                Section { Text("本机将成为此店铺的管理设备。请创建后维护实际金价、邀请员工，并导出加密备份。").font(.footnote).foregroundStyle(.secondary) }
                if let error { Text(error).foregroundStyle(.red) }
                Button("创建店铺") {
                    do { try model.createStore(name: name, displayName: person); dismiss() } catch { self.error = error.localizedDescription }
                }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || person.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.navigationTitle("创建店铺").toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
                .onAppear { person = model.state.displayName }
        }
    }
}

struct HomeView: View {
    @Environment(AppModel.self) private var model
    var open: (AppSheet) -> Void
    private var todayOrders: [Order] { model.visibleOrders.filter { Calendar.current.isDateInToday($0.completedAt ?? $0.createdAt) } }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(model.isManager ? "门店经营，一目了然。" : "今天，也要从容成交。")
                    .font(.system(.title2, design: .serif))
                VStack(alignment: .leading, spacing: 16) {
                    HStack { Text("今日门店金价").font(.subheadline); Spacer(); Text("门店设置价").font(.caption) }.foregroundStyle(.white.opacity(0.8))
                    HStack(alignment: .firstTextBaseline) { Text(model.currentStore?.pricing.goldPrice.yuan ?? "—").font(.system(size: 42, weight: .regular, design: .serif)); Text("元 / 克").font(.caption) }
                    Text("规则版本 \(model.currentStore?.pricing.version ?? 0) · 非实时行情").font(.caption2).foregroundStyle(.white.opacity(0.7))
                }.padding(22).frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(.white).background(Theme.green, in: RoundedRectangle(cornerRadius: 22))
                HStack {
                    Metric(name: "今日实收", value: todayOrders.reduce(Decimal.zero) { $0 + $1.netReceipt }.yuan)
                    Metric(name: "新品克重", value: todayOrders.reduce(Decimal.zero) { $0 + $1.netWeight }.plain + "g")
                    Metric(name: "有效订单", value: String(todayOrders.filter { $0.state == .completed }.count))
                }
                if model.currentMember?.active == false {
                    PaperCard { Label("等待入店核验或身份已停用", systemImage: "person.badge.clock"); Text("首次加入时，请让店长在同一 Wi-Fi 下打开本店页面。").font(.caption).foregroundStyle(.secondary); Button("重新连接") { model.attemptSync() } }
                } else {
                    HStack(spacing: 12) {
                        Button { open(model.isManager ? .rules : .quote(nil)) } label: { quick(model.isManager ? "计价与提成" : "快速开单", icon: model.isManager ? "slider.horizontal.3" : "arrow.triangle.2.circlepath", detail: model.isManager ? "按店铺配置规则" : "按克 / 一口价 / 换款") }
                        Button { open(model.isManager ? .inviteEmployee : .sync) } label: { quick(model.isManager ? "邀请员工" : "同步中心", icon: model.isManager ? "person.badge.plus" : "wifi", detail: model.isManager ? "扫码加入 · 独立身份" : "草稿留本机，完结后同步") }
                    }.buttonStyle(.plain)
                }
                Button { open(.sync) } label: {
                    PaperCard {
                        Label(model.isManager ? "接收状态" : "\(model.pendingOrders.count) 笔已完结订单待同步", systemImage: "arrow.triangle.2.circlepath")
                        Text(model.networkStatus).font(.caption).foregroundStyle(.secondary)
                    }
                }.buttonStyle(.plain)
                HStack { Text("最近单据").font(.headline); Spacer(); Button("查看全部") { model.selectedTab = 1 }.font(.caption) }
                if model.visibleOrders.isEmpty { ContentUnavailableView("暂无单据", systemImage: "doc.text", description: Text(model.isManager ? "收到员工同步后，会在这里显示。" : "从第一笔清晰的报价开始。")) }
                ForEach(Array(model.visibleOrders.prefix(3))) { order in NavigationLink { OrderDetailView(orderID: order.id, replica: !model.state.orders.contains(where: { $0.id == order.id }), open: open) } label: { OrderRow(order: order, replica: model.isManager && !model.state.orders.contains(where: { $0.id == order.id })) }.buttonStyle(.plain) }
                if model.isManager { Text("店长汇总以已接收数据为准。员工尚未上传的订单不计入。").font(.caption).foregroundStyle(.secondary) }
            }.padding(20)
        }.paperBackground()
    }
    private func quick(_ title: String, icon: String, detail: String) -> some View {
        PaperCard { Image(systemName: icon).foregroundStyle(Theme.gold).font(.title2); Text(title).font(.subheadline.bold()); Text(detail).font(.caption2).foregroundStyle(.secondary) }
    }
}
