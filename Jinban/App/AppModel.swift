import SwiftUI
import Observation
import CryptoKit
import MultipeerConnectivity
import LocalAuthentication
import Network
import UserNotifications
import JinbanCore

struct UserNotice: Identifiable { let id = UUID(); let title: String; let message: String }

@MainActor @Observable final class AppModel {
    private(set) var state = AppSnapshot()
    private(set) var isUnlocked = false
    private(set) var fatalStorageError: String?
    private(set) var networkStatus = "尚未开始连接"
    private(set) var wifiAvailable = false
    private(set) var connectedCount = 0
    var selectedTab = 0
    var notice: UserNotice?
    var importedInvitation: SignedInvitation?
    var quoteRequest = UUID()
    var importedBackupURL: URL?
    @ObservationIgnored private let peers = PeerSync()
    @ObservationIgnored private let network = NWPathMonitor()
    @ObservationIgnored private var foreground = false
    @ObservationIgnored private var authorizedPeers: [MCPeerID: UUID] = [:]
    @ObservationIgnored private var lastAttempt = Date.distantPast
    @ObservationIgnored private var startedStoreID: UUID?
    @ObservationIgnored private var wakeTask: Task<Void, Never>?
    @ObservationIgnored private var isUnlocking = false

    var currentStore: StoreProfile? { state.stores.first { $0.id == state.selectedStoreID } }
    var currentMember: Membership? {
        state.memberships.first { $0.storeID == state.selectedStoreID && state.ownMembershipIDs.contains($0.id) }
    }
    var isManager: Bool { currentMember?.role == .manager }
    var ownOrders: [Order] { state.orders.filter { $0.storeID == state.selectedStoreID && $0.authorID == currentMember?.id }.sorted { $0.updatedAt > $1.updatedAt } }
    var visibleOrders: [Order] {
        isManager ? (state.replicas.filter { $0.storeID == state.selectedStoreID } + ownOrders).sorted { $0.updatedAt > $1.updatedAt } : ownOrders
    }
    var pendingOrders: [Order] { ownOrders.filter(\.needsSync) }
    var customers: [Customer] { state.customers.filter { $0.storeID == state.selectedStoreID && $0.ownerID == currentMember?.id } }
    var products: [Product] { state.products.filter { $0.storeID == state.selectedStoreID } }

    init() {
        do {
            if let loaded = try DiskStore.load() {
                guard try KeyVault.identity().publicKey.x963Representation == loaded.identityPublicKey else { throw BusinessError.invalid("本地数据与设备身份不匹配，请恢复原备份。") }
                try Self.validate(loaded)
                state = loaded
            }
            if DiskStore.isUITesting, state.stores.isEmpty { try makeUITestStore() }
        } catch { fatalStorageError = "本地数据读取失败，原文件已保留。\n" + error.localizedDescription }
        peers.onStatus = { [weak self] text in self?.networkStatus = text; self?.connectedCount = self?.authorizedPeers.count ?? 0 }
        peers.onConnected = { [weak self] remote in self?.handleConnected(remote) }
        peers.onData = { [weak self] data, remote in self?.receive(data, from: remote) }
        peers.onDisconnected = { [weak self] remote in self?.authorizedPeers.removeValue(forKey: remote); self?.connectedCount = self?.authorizedPeers.count ?? 0 }
        network.pathUpdateHandler = { [weak self] path in
            let ready = path.status == .satisfied && path.usesInterfaceType(.wifi)
            Task { @MainActor in
                self?.wifiAvailable = ready
                if ready { self?.startNetworkIfNeeded() } else { self?.stopNetwork(); self?.networkStatus = "等待 Wi-Fi；已完结订单保留在本机" }
            }
        }
        if !DiskStore.isUITesting { network.start(queue: DispatchQueue(label: "app.jinban.network-path")) }
    }
    func report(_ error: Error) { notice = UserNotice(title: "操作未完成", message: error.localizedDescription) }
    func inform(_ title: String, _ message: String) { notice = UserNotice(title: title, message: message) }
    private func commit(_ next: AppSnapshot) throws { try Self.validate(next); try DiskStore.write(next); state = next }
    static func validate(_ next: AppSnapshot) throws {
        guard next.schemaVersion == 1, Set(next.stores.map(\.id)).count == next.stores.count,
              Set(next.memberships.map(\.id)).count == next.memberships.count,
              Set(next.orders.map(\.id)).count == next.orders.count,
              Set(next.replicas.map(\.id)).count == next.replicas.count else { throw BusinessError.invalid("数据结构或唯一编号无效。") }
        for own in next.memberships where next.ownMembershipIDs.contains(own.id) {
            guard own.publicKey == next.identityPublicKey,
                  let store = next.stores.first(where: { $0.id == own.storeID }),
                  own.role != .manager || store.ownerPublicKey == next.identityPublicKey else { throw BusinessError.forbidden }
        }
        for store in next.stores {
            _ = try store.pricing.validated()
            try ManagedPolicy.verify(store.pricing, storeID: store.id, ownerPublicKey: store.ownerPublicKey)
        }
    }
    func activate(_ active: Bool) {
        foreground = active
        if !active { isUnlocked = false; stopNetwork(); wakeTask?.cancel(); wakeTask = nil; return }
        Task { await unlock() }
    }
    func unlock() async {
        guard foreground, fatalStorageError == nil else { return }
        if isUnlocked { startNetworkIfNeeded(); startTicker(); return }
        guard !isUnlocking else { return }
        isUnlocking = true
        defer { isUnlocking = false }
        if DiskStore.isUITesting || state.stores.isEmpty { isUnlocked = true; startNetworkIfNeeded(); startTicker(); return }
        let context = LAContext()
        do {
            let accepted = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "解锁金伴，查看本机客户和订单")
            guard accepted, foreground else { return }
            isUnlocked = true; startNetworkIfNeeded(); startTicker()
        } catch { networkStatus = "已锁定，点击解锁后继续" }
    }
    private func startTicker() {
        guard wakeTask == nil else { return }
        wakeTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.checkSchedule()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }
    func createStore(name: String, displayName: String) throws {
        guard fatalStorageError == nil, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw BusinessError.invalid("请填写店铺和本人姓名。") }
        let key = try KeyVault.identity(create: state.stores.isEmpty)
        var next = state
        next.identityPublicKey = key.publicKey.x963Representation; next.displayName = displayName
        var store = StoreProfile(name: name, ownerPublicKey: next.identityPublicKey)
        store.pricing = try ManagedPolicy.approve(store.pricing, storeID: store.id, using: key)
        let member = Membership(storeID: store.id, name: displayName, role: .manager, publicKey: next.identityPublicKey)
        next.stores.append(store); next.memberships.append(member); next.ownMembershipIDs.append(member.id); next.selectedStoreID = store.id
        try commit(next); isUnlocked = true; restartNetwork()
    }
    private func makeUITestStore() throws { try createStore(name: "界面测试店", displayName: "测试店长") }
    func selectStore(_ store: StoreProfile) throws {
        guard state.ownMembershipIDs.contains(where: { id in state.memberships.contains { $0.id == id && $0.storeID == store.id } }) else { throw BusinessError.forbidden }
        var next = state; next.selectedStoreID = store.id; try commit(next)
        selectedTab = 0; restartNetwork()
    }
    func updateRules(_ rules: PricingRule) throws {
        guard isManager, let store = currentStore else { throw BusinessError.forbidden }
        var next = state, updated = try rules.validated(); updated.version = store.pricing.version + 1
        updated = try ManagedPolicy.approve(updated, storeID: store.id, using: KeyVault.identity())
        guard let index = next.stores.firstIndex(where: { $0.id == store.id }) else { throw BusinessError.forbidden }
        next.stores[index].pricing = updated; try commit(next)
        for (peer, employeeID) in authorizedPeers {
            try? send(updated, kind: .rules, employeeID: employeeID, to: peer)
        }
        Task { await scheduleClosingReminders(requestPermission: false) }
    }
    func saveOrder(input: QuoteInput, rule: PricingRule, existing: Order? = nil, complete: Bool, reason: String = "") throws {
        guard let store = currentStore, let actor = currentMember, actor.active else { throw BusinessError.forbidden }
        try ManagedPolicy.verify(rule, storeID: store.id, ownerPublicKey: store.ownerPublicKey)
        var order: Order
        if let existing {
            guard existing.storeID == store.id, existing.authorID == actor.id,
                  state.orders.contains(where: { $0.id == existing.id && $0.revision == existing.revision }) else { throw BusinessError.forbidden }
            if existing.state == .draft {
                order = existing; order.input = input; order.rule = rule; order.updatedAt = Date()
                if complete { order = try OrderActions.complete(order, actor: actor) }
            } else {
                guard complete else { throw BusinessError.invalid("已完结单的更正必须再次确认完结。") }
                order = try OrderActions.correct(existing, input: input, rule: rule, reason: reason, actor: actor)
            }
        } else {
            order = Order(storeID: store.id, authorID: actor.id, authorName: actor.name, input: input, rule: rule)
            if complete { order = try OrderActions.complete(order, actor: actor) }
        }
        var next = state
        if let index = next.orders.firstIndex(where: { $0.id == order.id }) { next.orders[index] = order } else { next.orders.append(order) }
        try commit(next)
        if complete { attemptSync() }
    }
    func reverseOrder(_ order: Order, state target: OrderState, reason: String) throws {
        guard let actor = currentMember, let index = state.orders.firstIndex(where: { $0.id == order.id }) else { throw BusinessError.forbidden }
        let changed = try OrderActions.reverse(order, to: target, reason: reason, actor: actor)
        var next = state; next.orders[index] = changed; try commit(next); attemptSync()
    }
    func saveCustomer(_ customer: Customer) throws {
        guard customer.storeID == state.selectedStoreID, customer.ownerID == currentMember?.id else { throw BusinessError.forbidden }
        var next = state
        if let index = next.customers.firstIndex(where: { $0.id == customer.id }) { next.customers[index] = customer } else { next.customers.append(customer) }
        try commit(next)
    }
    func saveProduct(_ product: Product, image: Data?) throws {
        guard product.storeID == state.selectedStoreID else { throw BusinessError.forbidden }
        var product = product
        if let image {
            guard image.count <= 5_000_000 else { throw BusinessError.invalid("照片过大，请选择较小的图片。") }
            let filename = product.id.uuidString + ".jpg"
            try FileManager.default.createDirectory(at: DiskStore.directory, withIntermediateDirectories: true)
            try image.write(to: DiskStore.photo(filename), options: [.atomic, .completeFileProtection]); product.photoFilename = filename
        }
        var next = state
        if let index = next.products.firstIndex(where: { $0.id == product.id }) { next.products[index] = product } else { next.products.append(product) }
        try commit(next)
    }
    func makeInvitation(name: String) throws -> SignedInvitation {
        guard isManager, let store = currentStore, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw BusinessError.invalid("请填写受邀员工姓名。") }
        var record = state.invitations.last(where: { $0.storeID == store.id && $0.name == name && $0.claimedPublicKey == nil }) ?? InviteRecord(storeID: store.id, name: name, expiresAt: Date().addingTimeInterval(24 * 3600))
        record.expiresAt = Date().addingTimeInterval(24 * 3600)
        let secret = try KeyVault.get(KeyVault.reference(store: store.id, employee: record.employeeID)) ?? KeyVault.randomKey()
        try KeyVault.set(secret, name: KeyVault.reference(store: store.id, employee: record.employeeID))
        let card = InvitationCard(invitationID: record.id, store: store, employeeID: record.employeeID, name: name, transportKey: secret, expiresAt: record.expiresAt)
        let data = try JSONEncoder().encode(card)
        let signed = SignedInvitation(payload: data, signature: try KeyVault.identity().signature(for: data).rawRepresentation)
        var next = state
        if let index = next.invitations.firstIndex(where: { $0.id == record.id }) { next.invitations[index] = record } else { next.invitations.append(record) }
        try commit(next)
        return signed
    }
    func join(_ invitation: SignedInvitation) throws {
        let card = try invitation.validated()
        if let existing = state.memberships.first(where: { $0.storeID == card.store.id && state.ownMembershipIDs.contains($0.id) }) {
            guard !existing.active, existing.id == card.employeeID, state.stores.first(where: { $0.id == card.store.id })?.ownerPublicKey == card.store.ownerPublicKey else { throw BusinessError.invalid("本机已有此店身份；待核验邀请请让店长续期原邀请。") }
            try KeyVault.set(card.transportKey, name: KeyVault.reference(store: card.store.id, employee: card.employeeID))
            importedInvitation = nil; restartNetwork(); return
        }
        let identity = try KeyVault.identity(create: state.stores.isEmpty)
        try KeyVault.set(card.transportKey, name: KeyVault.reference(store: card.store.id, employee: card.employeeID))
        var next = state
        next.identityPublicKey = identity.publicKey.x963Representation
        if next.displayName.isEmpty { next.displayName = card.name }
        let member = Membership(id: card.employeeID, storeID: card.store.id, name: card.name, role: .salesperson, publicKey: next.identityPublicKey, active: false, enrollmentID: card.invitationID)
        next.stores.append(card.store); next.memberships.append(member); next.ownMembershipIDs.append(member.id); next.selectedStoreID = card.store.id
        try commit(next); importedInvitation = nil; isUnlocked = true; restartNetwork()
    }
    func deactivate(_ member: Membership) throws {
        guard isManager, member.storeID == state.selectedStoreID, member.role == .salesperson,
              let index = state.memberships.firstIndex(where: { $0.id == member.id }) else { throw BusinessError.forbidden }
        var next = state; next.memberships[index].active = false; try commit(next)
        for (peer, employeeID) in authorizedPeers where employeeID == member.id {
            guard let store = currentStore else { continue }
            try? send(WelcomeBody(store: store, membership: next.memberships[index]), kind: .welcome, employeeID: employeeID, to: peer)
        }
    }
    func importURL(_ url: URL) {
        do {
            if url.scheme == "jinban", let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "invite" })?.value,
               let data = Data(base64Encoded: value) {
                try stageInvitation(data); return
            }
            let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max
            guard size <= 64_000_000 else { throw BusinessError.invalid("导入文件过大。") }
            if url.pathExtension.lowercased() == "jinbanbackup" {
                let local = FileManager.default.temporaryDirectory.appendingPathComponent("import-" + UUID().uuidString + ".jinbanbackup")
                try Data(contentsOf: url).write(to: local, options: [.atomic, .completeFileProtection])
                importedBackupURL = local
            } else { try stageInvitation(Data(contentsOf: url)) }
        } catch { report(error) }
    }
    func stageInvitation(_ data: Data) throws {
        guard data.count <= 24_000 else { throw BusinessError.invalid("邀请内容过大。") }
        let signed = try JSONDecoder().decode(SignedInvitation.self, from: data)
        _ = try signed.validated(); importedInvitation = signed
    }
    private func stopNetwork() {
        peers.stop(); startedStoreID = nil; authorizedPeers.removeAll(); connectedCount = 0
    }
    private func restartNetwork() { stopNetwork(); startNetworkIfNeeded() }
    private func startNetworkIfNeeded() {
        guard foreground, isUnlocked, wifiAvailable, fatalStorageError == nil, let store = currentStore, let member = currentMember,
              startedStoreID != store.id else { return }
        if member.role == .manager && !member.active { return }
        peers.start(storeID: store.id, member: member); startedStoreID = store.id
    }
    func attemptSync() {
        guard foreground, isUnlocked else { return }
        startNetworkIfNeeded()
        guard currentMember?.role == .salesperson else { return }
        for peer in authorizedPeers.keys { sendPending(to: peer) }
        if authorizedPeers.isEmpty, peers.connectedPeers.isEmpty, Date().timeIntervalSince(lastAttempt) > 20 {
            lastAttempt = Date(); restartNetwork()
        }
    }
    private func checkSchedule() {
        guard let store = currentStore, let member = currentMember, foreground, isUnlocked else { return }
        if member.role == .salesperson, authorizedPeers.isEmpty { attemptSync(); return }
        var next = state
        let trigger = next.schedule.shouldTrigger(store: store.id, reachable: !authorizedPeers.isEmpty, now: Date(), closingHour: store.pricing.closingHour, closingMinute: store.pricing.closingMinute)
        if trigger { do { try commit(next); attemptSync() } catch { report(error) }; return }
        if !pendingOrders.isEmpty { attemptSync() }
    }
    private func handleConnected(_ peer: MCPeerID) {
        guard let member = currentMember, member.role == .salesperson else { return }
        do { try send(HelloBody(invitationID: member.enrollmentID), kind: .hello, employeeID: member.id, to: peer) } catch { report(error) }
    }
    private func send<T: Encodable>(_ body: T, kind: MessageKind, employeeID: UUID, to peer: MCPeerID) throws {
        guard let storeID = state.selectedStoreID else { throw BusinessError.forbidden }
        try peers.send(WireCodec.encode(body, kind: kind, storeID: storeID, employeeID: employeeID), to: peer)
    }
    private func sendPending(to peer: MCPeerID) {
        guard let member = currentMember, member.active, member.role == .salesperson,
              authorizedPeers[peer] == member.id else { return }
        let batch = Array(pendingOrders.prefix(25))
        guard !batch.isEmpty else { return }
        do { try send(batch, kind: .orders, employeeID: member.id, to: peer); networkStatus = "正在传输 \(batch.count) 单，等待设备持久化回执" } catch { networkStatus = error.localizedDescription }
    }
    private func receive(_ data: Data, from peer: MCPeerID) {
        guard foreground, isUnlocked, let store = currentStore, let own = currentMember else { return }
        do {
            let (envelope, message) = try WireCodec.decode(data, storeID: store.id)
            let decoder = JSONDecoder()
            if own.role == .manager {
                if message.kind == .hello {
                    let hello = try decoder.decode(HelloBody.self, from: message.payload)
                    var next = state
                    let member: Membership
                    if let enrolled = next.memberships.first(where: { $0.storeID == store.id && $0.id == envelope.employeeID }) {
                        guard enrolled.publicKey == message.publicKey, enrolled.role == .salesperson else { throw BusinessError.forbidden }
                        member = enrolled
                    } else {
                        guard let index = next.invitations.firstIndex(where: { $0.id == hello.invitationID && $0.storeID == store.id && $0.employeeID == envelope.employeeID }),
                              next.invitations[index].expiresAt > Date(), next.invitations[index].claimedPublicKey == nil else { throw BusinessError.forbidden }
                        let invite = next.invitations[index]
                        member = Membership(id: invite.employeeID, storeID: store.id, name: invite.name, role: .salesperson, publicKey: message.publicKey, enrollmentID: invite.id)
                        next.invitations[index].claimedPublicKey = message.publicKey; next.memberships.append(member)
                        try commit(next)
                    }
                    if member.active { authorizedPeers[peer] = member.id; connectedCount = authorizedPeers.count }
                    try send(WelcomeBody(store: store, membership: member), kind: .welcome, employeeID: member.id, to: peer)
                    networkStatus = member.active ? "员工身份核验完成，自动接收已完结单" : "员工已停用，不接收业务"
                } else if message.kind == .orders {
                    guard authorizedPeers[peer] == envelope.employeeID,
                          let sender = state.memberships.first(where: { $0.id == envelope.employeeID && $0.storeID == store.id && $0.active && $0.publicKey == message.publicKey }) else { throw BusinessError.forbidden }
                    let orders = try decoder.decode([Order].self, from: message.payload)
                    for order in orders { try ManagedPolicy.verify(order.rule, storeID: store.id, ownerPublicKey: store.ownerPublicKey) }
                    let result = try ReplicaMerger.merge(orders, into: state.replicas, sender: sender)
                    var next = state; next.replicas = result.orders; next.lastSync[store.id] = Date()
                    try commit(next) // Persist first. This is a machine acknowledgment, never manager approval.
                    try send(AcknowledgmentBody(items: result.acknowledgments), kind: .acknowledgment, employeeID: sender.id, to: peer)
                    networkStatus = "已自动接收并保存 \(orders.count) 单"
                } else { throw BusinessError.forbidden }
            } else {
                guard envelope.employeeID == own.id, message.publicKey == store.ownerPublicKey else { throw BusinessError.forbidden }
                switch message.kind {
                case .welcome:
                    let welcome = try decoder.decode(WelcomeBody.self, from: message.payload)
                    guard welcome.store.id == store.id, welcome.store.ownerPublicKey == store.ownerPublicKey,
                          welcome.membership.id == own.id, welcome.membership.storeID == store.id,
                          welcome.membership.role == .salesperson, welcome.membership.publicKey == state.identityPublicKey,
                          let index = state.memberships.firstIndex(where: { $0.id == own.id }) else { throw BusinessError.forbidden }
                    var next = state; next.memberships[index] = welcome.membership
                    if let storeIndex = next.stores.firstIndex(where: { $0.id == store.id }), welcome.store.pricing.version >= store.pricing.version { next.stores[storeIndex] = welcome.store }
                    try commit(next)
                    guard welcome.membership.active else { authorizedPeers.removeValue(forKey: peer); networkStatus = "此店铺身份已停用，数据仍保留本机"; return }
                    authorizedPeers[peer] = own.id; connectedCount = authorizedPeers.count
                    networkStatus = "店长身份核验完成"; checkSchedule()
                case .acknowledgment:
                    guard authorizedPeers[peer] == own.id, own.active else { throw BusinessError.forbidden }
                    let ack = try decoder.decode(AcknowledgmentBody.self, from: message.payload)
                    var next = state; next.orders = ReplicaMerger.apply(ack.items, to: state.orders, storeID: store.id, authorID: own.id); next.lastSync[store.id] = Date()
                    try commit(next); networkStatus = "店长已保存，待同步 \(pendingOrders.count) 单"; sendPending(to: peer)
                case .rules:
                    guard authorizedPeers[peer] == own.id, own.active else { throw BusinessError.forbidden }
                    let rules = try decoder.decode(PricingRule.self, from: message.payload)
                    if rules.version > store.pricing.version, let index = state.stores.firstIndex(where: { $0.id == store.id }) {
                        var next = state; next.stores[index].pricing = try rules.validated(); try commit(next)
                    }
                case .rejection: networkStatus = try decoder.decode(RejectionBody.self, from: message.payload).message
                default: throw BusinessError.forbidden
                }
            }
        } catch { networkStatus = "同步未完成：" + error.localizedDescription }
    }
    func scheduleClosingReminders(requestPermission: Bool) async {
        let center = UNUserNotificationCenter.current()
        if requestPermission {
            do { _ = try await center.requestAuthorization(options: [.alert, .sound]) } catch { report(error); return }
        }
        let authorization: UNAuthorizationStatus = await withCheckedContinuation { continuation in
            center.getNotificationSettings { settings in continuation.resume(returning: settings.authorizationStatus) }
        }
        guard authorization == .authorized || authorization == .provisional else { return }
        for store in state.stores {
            let content = UNMutableNotificationContent()
            content.title = "下班前检查同步"
            content.body = "打开金伴，检查已完结订单是否传至店长手机。"
            content.sound = .default
            let trigger = UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: store.pricing.closingHour, minute: store.pricing.closingMinute), repeats: true)
            do { try await center.add(UNNotificationRequest(identifier: "closing." + store.id.uuidString, content: content, trigger: trigger)) } catch { report(error) }
        }
    }
    func replaceFromBackup(_ backup: BackupPayload) throws {
        try Self.validate(backup.snapshot)
        let identity = try P256.Signing.PrivateKey(rawRepresentation: backup.privateKey)
        guard identity.publicKey.x963Representation == backup.snapshot.identityPublicKey else { throw BusinessError.invalid("备份身份不匹配。") }
        stopNetwork()
        let oldIdentity = try KeyVault.get("identity-v1")
        var oldKeys: [String: Data] = [:]
        for name in backup.pairingKeys.keys { if let data = try KeyVault.get(name) { oldKeys[name] = data } }
        do {
            try FileManager.default.createDirectory(at: DiskStore.directory, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
            for (name, data) in backup.pairingKeys { try KeyVault.set(data, name: name) }
            try KeyVault.set(backup.privateKey, name: "identity-v1")
            var restored = backup.snapshot
            for (name, data) in backup.photos {
                let stagedName = UUID().uuidString + ".jpg"
                try data.write(to: DiskStore.photo(stagedName), options: [.atomic, .completeFileProtection])
                for index in restored.products.indices where restored.products[index].photoFilename == name { restored.products[index].photoFilename = stagedName }
            }
            try commit(restored); fatalStorageError = nil; isUnlocked = false
        } catch {
            if let oldIdentity { try? KeyVault.set(oldIdentity, name: "identity-v1") }
            for (name, data) in oldKeys { try? KeyVault.set(data, name: name) }
            throw error
        }
    }
    func markBackupCreated() throws { var next = state; next.lastBackup = Date(); try commit(next) }
}
