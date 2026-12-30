import SwiftUI
import JinbanCore

struct BackupView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var importedURL: URL?
    @State private var password = ""
    @State private var repeatPassword = ""
    @State private var restorePhrase = ""
    @State private var busy = false
    @State private var error: String?
    @State private var document = BinaryDocument(data: Data())
    @State private var exporting = false
    @State private var decoded: BackupPayload?
    var body: some View {
        NavigationStack {
            Form {
                Section(importedURL == nil ? "创建加密备份" : "解密并核对备份") {
                    SecureField("备份密码（至少 10 个字符）", text: $password).textContentType(importedURL == nil ? .newPassword : .password)
                    if importedURL == nil { SecureField("再次输入密码", text: $repeatPassword) }
                    Text("备份包含本机业务、照片和身份凭据。换机恢复后使用原身份，请停止使用旧设备开单，避免两台手机产生同一版本的冲突。").font(.caption).foregroundStyle(.secondary)
                    if busy { ProgressView("正在处理…") }
                    else if importedURL == nil { Button("加密并选择保存位置") { createBackup() }.disabled(password.count < 10 || password != repeatPassword) }
                    else if decoded == nil { Button("解密备份") { decodeBackup() }.disabled(password.isEmpty) }
                }
                if let decoded {
                    Section("恢复预览") {
                        LabeledContent("身份", value: decoded.snapshot.displayName)
                        LabeledContent("店铺", value: String(decoded.snapshot.stores.count))
                        LabeledContent("本机订单", value: String(decoded.snapshot.orders.count))
                        LabeledContent("店长副本", value: String(decoded.snapshot.replicas.count))
                        Text("恢复会替换此应用当前本机业务与身份，请先导出当前备份。原备份文件保持不变。").font(.caption).foregroundStyle(.red)
                        TextField("输入“恢复”后继续", text: $restorePhrase)
                        Button("替换本机数据并恢复", role: .destructive) {
                            do { try model.replaceFromBackup(decoded); dismiss() } catch { self.error = error.localizedDescription }
                        }.disabled(restorePhrase != "恢复" || busy)
                    }
                }
                if let error { Text(error).font(.caption).foregroundStyle(.red) }
            }.paperBackground().navigationTitle(importedURL == nil ? "加密备份" : "恢复备份")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() }.disabled(busy) } }
                .fileExporter(isPresented: $exporting, document: document, contentType: .jinbanBackup, defaultFilename: "金伴备份-" + String(Date().ISO8601Format().prefix(10))) { result in
                    switch result {
                    case .success: do { try model.markBackupCreated() } catch { self.error = error.localizedDescription }
                    case .failure(let error): self.error = error.localizedDescription
                    }
                }
                .onDisappear {
                    if let importedURL, importedURL.standardizedFileURL.path.hasPrefix(FileManager.default.temporaryDirectory.standardizedFileURL.path), importedURL.lastPathComponent.hasPrefix("import-") { try? FileManager.default.removeItem(at: importedURL) }
                }
        }
    }
    private func createBackup() {
        busy = true; error = nil
        Task {
            defer { busy = false }
            do {
                let payload = try BackupService.collect(model.state), password = password
                let data = try await Task.detached(priority: .userInitiated) { try BackupService.encrypt(payload, password: password) }.value
                document = BinaryDocument(data: data); exporting = true
            } catch { self.error = error.localizedDescription }
        }
    }
    private func decodeBackup() {
        guard let importedURL else { return }; busy = true; error = nil
        Task {
            defer { busy = false }
            do {
                let data = try Data(contentsOf: importedURL), password = password
                decoded = try await Task.detached(priority: .userInitiated) { try BackupService.decrypt(data, password: password) }.value
            } catch { self.error = error.localizedDescription }
        }
    }
}
