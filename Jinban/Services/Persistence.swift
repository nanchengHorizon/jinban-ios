import Foundation
import CryptoKit
import Security
import JinbanCore

struct InviteRecord: Codable, Identifiable {
    var id = UUID()
    var storeID: UUID
    var employeeID = UUID()
    var name: String
    var expiresAt: Date
    var claimedPublicKey: Data?
}
struct AppSnapshot: Codable {
    var schemaVersion = 1
    var displayName = ""
    var identityPublicKey = Data()
    var stores: [StoreProfile] = []
    var memberships: [Membership] = []
    var ownMembershipIDs: [UUID] = []
    var invitations: [InviteRecord] = []
    var orders: [Order] = []
    var replicas: [Order] = []
    var customers: [Customer] = []
    var products: [Product] = []
    var selectedStoreID: UUID?
    var schedule = SyncSchedule()
    var lastSync: [UUID: Date] = [:]
    var lastBackup: Date?
}

enum DiskStore {
    static var isUITesting: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-ui-testing")
        #else
        return false
        #endif
    }
    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(isUITesting ? "JinbanUITests" : "Jinban", isDirectory: true)
    }
    static var file: URL { directory.appendingPathComponent("ledger-v1.json") }
    static func load() throws -> AppSnapshot? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let state = try JSONDecoder().decode(AppSnapshot.self, from: Data(contentsOf: file))
        guard state.schemaVersion == 1 else { throw BusinessError.unsupportedVersion }
        return state
    }
    static func write(_ state: AppSnapshot) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.complete])
        var excluded = directory
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        try excluded.setResourceValues(values)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(state)
        try data.write(to: file, options: [.atomic, .completeFileProtection])
    }
    static func photo(_ name: String) throws -> URL {
        guard name == URL(fileURLWithPath: name).lastPathComponent, name.hasSuffix(".jpg") else { throw BusinessError.forbidden }
        return directory.appendingPathComponent(name)
    }
}

enum KeyVault {
    static var service: String { DiskStore.isUITesting ? "app.jinban.tests" : "app.jinban.identity" }
    static func get(_ name: String) throws -> Data? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: name,
            kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw BusinessError.invalid("无法读取设备钥匙串（\(status)）。") }
        return data
    }
    static func set(_ value: Data, name: String) throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: name]
        let update: [String: Any] = [kSecValueData as String: value,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query; update.forEach { insert[$0.key] = $0.value }
            guard SecItemAdd(insert as CFDictionary, nil) == errSecSuccess else { throw BusinessError.invalid("设备密钥保存失败。") }
        } else if status != errSecSuccess { throw BusinessError.invalid("设备密钥更新失败（\(status)）。") }
    }
    static func identity(create: Bool = false) throws -> P256.Signing.PrivateKey {
        if let data = try get("identity-v1") { return try P256.Signing.PrivateKey(rawRepresentation: data) }
        guard create else { throw BusinessError.invalid("缺少本机身份密钥，请从加密备份恢复；不会自动创建新身份覆盖原记录。") }
        let key = P256.Signing.PrivateKey(); try set(key.rawRepresentation, name: "identity-v1"); return key
    }
    static func reference(store: UUID, employee: UUID) -> String { "pair.\(store.uuidString).\(employee.uuidString)" }
    static func pairingKey(store: UUID, employee: UUID) throws -> Data {
        guard let key = try get(reference(store: store, employee: employee)), key.count == 32 else { throw BusinessError.invalid("缺少该店铺的配对密钥，请恢复备份或重新入店。") }
        return key
    }
    static func randomKey() throws -> Data {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw BusinessError.invalid("无法生成配对密钥。") }
        return Data(bytes)
    }
}

struct InvitationCard: Codable {
    var version = 1
    var invitationID: UUID
    var store: StoreProfile
    var employeeID: UUID
    var name: String
    var transportKey: Data
    var expiresAt: Date
}
struct SignedInvitation: Codable {
    var payload: Data
    var signature: Data
    func validated() throws -> InvitationCard {
        let card = try JSONDecoder().decode(InvitationCard.self, from: payload)
        guard card.version == 1, card.transportKey.count == 32, card.expiresAt > Date(),
              !card.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw BusinessError.invalid("邀请已过期或内容无效。") }
        let key = try P256.Signing.PublicKey(x963Representation: card.store.ownerPublicKey)
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: signature)
        guard key.isValidSignature(signature, for: payload) else { throw BusinessError.invalid("邀请签名无效。") }
        return card
    }
}

enum MessageKind: String, Codable { case hello, welcome, orders, acknowledgment, rules, rejection }
struct SignedMessage: Codable {
    var kind: MessageKind
    var payload: Data
    var publicKey: Data
    var signature: Data
}
struct WireEnvelope: Codable {
    var version = 1
    var storeID: UUID
    var employeeID: UUID
    var sealed: Data
}
struct HelloBody: Codable { var invitationID: UUID? }
struct WelcomeBody: Codable { var store: StoreProfile; var membership: Membership }
struct AcknowledgmentBody: Codable { var items: [ReceiptAcknowledgment] }
struct RejectionBody: Codable { var message: String }

private struct CommissionAuthorization: Codable {
    var storeID: UUID
    var version: Int
    var commission: CommissionRule
}
enum ManagedPolicy {
    static func approve(_ rule: PricingRule, storeID: UUID, using privateKey: P256.Signing.PrivateKey) throws -> PricingRule {
        var result = rule
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let payload = try encoder.encode(CommissionAuthorization(storeID: storeID, version: rule.version, commission: rule.commission))
        result.commissionProof = payload
        result.commissionSignature = try privateKey.signature(for: payload).rawRepresentation
        return result
    }
    static func verify(_ rule: PricingRule, storeID: UUID, ownerPublicKey: Data) throws {
        guard let payload = rule.commissionProof, let signature = rule.commissionSignature else { throw BusinessError.invalid("缺少店长签发的提成规则凭证。") }
        let proof = try JSONDecoder().decode(CommissionAuthorization.self, from: payload)
        let key = try P256.Signing.PublicKey(x963Representation: ownerPublicKey)
        guard proof.storeID == storeID, proof.version == rule.version, proof.commission == rule.commission,
              key.isValidSignature(try P256.Signing.ECDSASignature(rawRepresentation: signature), for: payload) else { throw BusinessError.invalid("提成规则与店长签发的凭证不一致。") }
    }
}

enum WireCodec {
    static func context(storeID: UUID, employeeID: UUID) -> Data { Data("jinban-v1:\(storeID.uuidString):\(employeeID.uuidString)".utf8) }
    static func signatureInput(context: Data, kind: MessageKind, payload: Data) -> Data {
        context + Data([0]) + Data(kind.rawValue.utf8) + Data([0]) + payload
    }
    static func encode<T: Encodable>(_ body: T, kind: MessageKind, storeID: UUID, employeeID: UUID) throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let payload = try encoder.encode(body), context = context(storeID: storeID, employeeID: employeeID)
        let identity = try KeyVault.identity()
        let signature = try identity.signature(for: signatureInput(context: context, kind: kind, payload: payload))
        let signed = SignedMessage(kind: kind, payload: payload, publicKey: identity.publicKey.x963Representation, signature: signature.rawRepresentation)
        let key = SymmetricKey(data: try KeyVault.pairingKey(store: storeID, employee: employeeID))
        let sealed = try AES.GCM.seal(encoder.encode(signed), using: key, authenticating: context)
        guard let combined = sealed.combined else { throw BusinessError.invalid("同步消息加密失败。") }
        return try encoder.encode(WireEnvelope(storeID: storeID, employeeID: employeeID, sealed: combined))
    }
    static func decode(_ data: Data, storeID: UUID) throws -> (WireEnvelope, SignedMessage) {
        guard data.count <= 4_000_000 else { throw BusinessError.invalid("同步消息过大。") }
        let decoder = JSONDecoder(), envelope = try decoder.decode(WireEnvelope.self, from: data)
        guard envelope.version == 1, envelope.storeID == storeID else { throw BusinessError.forbidden }
        let context = context(storeID: envelope.storeID, employeeID: envelope.employeeID)
        let key = SymmetricKey(data: try KeyVault.pairingKey(store: envelope.storeID, employee: envelope.employeeID))
        let plaintext = try AES.GCM.open(AES.GCM.SealedBox(combined: envelope.sealed), using: key, authenticating: context)
        let signed = try decoder.decode(SignedMessage.self, from: plaintext)
        let publicKey = try P256.Signing.PublicKey(x963Representation: signed.publicKey)
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: signed.signature)
        guard publicKey.isValidSignature(signature, for: signatureInput(context: context, kind: signed.kind, payload: signed.payload)) else { throw BusinessError.forbidden }
        return (envelope, signed)
    }
}
