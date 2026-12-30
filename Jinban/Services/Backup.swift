import Foundation
import CryptoKit
import CommonCrypto
import JinbanCore

struct BackupPayload: Codable {
    var version = 1
    var snapshot: AppSnapshot
    var privateKey: Data
    var pairingKeys: [String: Data]
    var photos: [String: Data]
}
private struct EncryptedBackup: Codable {
    var version = 1
    var rounds: UInt32
    var salt: Data
    var sealed: Data
}

enum BackupService {
    private static let rounds: UInt32 = 310_000
    private static func derive(password: String, salt: Data, rounds: UInt32) throws -> SymmetricKey {
        guard salt.count == 16, rounds >= 100_000, rounds <= 1_000_000 else { throw BusinessError.invalid("备份加密参数无效。") }
        var derived = [UInt8](repeating: 0, count: 32)
        let status = password.withCString { passwordBytes in
            salt.withUnsafeBytes { saltBytes in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), passwordBytes, password.utf8.count,
                    saltBytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds, &derived, 32)
            }
        }
        guard status == kCCSuccess else { throw BusinessError.invalid("无法生成备份加密密钥。") }
        return SymmetricKey(data: derived)
    }
    private static func context(rounds: UInt32, salt: Data) -> Data { Data("jinban-backup-v1:\(rounds):".utf8) + salt }
    @MainActor static func collect(_ state: AppSnapshot) throws -> BackupPayload {
        var keys: [String: Data] = [:], photos: [String: Data] = [:]
        for member in state.memberships where member.role == .salesperson {
            let name = KeyVault.reference(store: member.storeID, employee: member.id)
            if let value = try KeyVault.get(name) { keys[name] = value }
        }
        for invitation in state.invitations {
            let name = KeyVault.reference(store: invitation.storeID, employee: invitation.employeeID)
            if let value = try KeyVault.get(name) { keys[name] = value }
        }
        for product in state.products {
            if let name = product.photoFilename { photos[name] = try Data(contentsOf: DiskStore.photo(name)) }
        }
        return BackupPayload(snapshot: state, privateKey: try KeyVault.identity().rawRepresentation, pairingKeys: keys, photos: photos)
    }
    static func encrypt(_ payload: BackupPayload, password: String) throws -> Data {
        guard password.count >= 10 else { throw BusinessError.invalid("备份密码至少 10 个字符。") }
        let salt = try KeyVault.randomKey().prefix(16)
        let key = try derive(password: password, salt: Data(salt), rounds: rounds)
        let plaintext = try JSONEncoder().encode(payload)
        guard plaintext.count <= 45_000_000 else { throw BusinessError.invalid("备份数据超过 45 MB，请先整理商品照片。") }
        let box = try AES.GCM.seal(plaintext, using: key, authenticating: context(rounds: rounds, salt: Data(salt)))
        guard let combined = box.combined else { throw BusinessError.invalid("备份加密失败。") }
        return try JSONEncoder().encode(EncryptedBackup(rounds: rounds, salt: Data(salt), sealed: combined))
    }
    static func decrypt(_ data: Data, password: String) throws -> BackupPayload {
        guard data.count <= 64_000_000 else { throw BusinessError.invalid("备份文件过大。") }
        let envelope = try JSONDecoder().decode(EncryptedBackup.self, from: data)
        guard envelope.version == 1 else { throw BusinessError.unsupportedVersion }
        let key = try derive(password: password, salt: envelope.salt, rounds: envelope.rounds)
        let plaintext: Data
        do { plaintext = try AES.GCM.open(AES.GCM.SealedBox(combined: envelope.sealed), using: key, authenticating: context(rounds: envelope.rounds, salt: envelope.salt)) }
        catch { throw BusinessError.invalid("密码错误或备份文件已损坏。") }
        let payload = try JSONDecoder().decode(BackupPayload.self, from: plaintext)
        guard payload.version == 1, payload.pairingKeys.allSatisfy({ $0.key.hasPrefix("pair.") && $0.value.count == 32 }),
              payload.photos.allSatisfy({ $0.key == URL(fileURLWithPath: $0.key).lastPathComponent && $0.key.hasSuffix(".jpg") && $0.value.count <= 5_000_000 }) else { throw BusinessError.invalid("备份内容校验失败。") }
        return payload
    }
}
