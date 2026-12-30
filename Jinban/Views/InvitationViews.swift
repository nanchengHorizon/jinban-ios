import SwiftUI
import AVFoundation
import CoreImage.CIFilterBuiltins
import UniformTypeIdentifiers
import JinbanCore

extension UTType {
    static let jinbanInvitation = UTType(exportedAs: "app.jinban.invitation", conformingTo: .json)
    static let jinbanBackup = UTType(exportedAs: "app.jinban.backup", conformingTo: .data)
}
struct BinaryDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data, .jinbanInvitation, .jinbanBackup] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw BusinessError.invalid("无法读取文件。") }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct InviteEmployeeView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var signed: SignedInvitation?
    @State private var qr: UIImage?
    @State private var share: SharePayload?
    @State private var error: String?
    var body: some View {
        NavigationStack {
            Form {
                Section("邀请加入当前店铺") { TextField("员工姓名", text: $name); Text(model.currentStore?.name ?? "").font(.caption).foregroundStyle(.secondary) }
                if let qr {
                    Section("请员工使用金伴扫码") { Image(uiImage: qr).interpolation(.none).resizable().scaledToFit().frame(maxWidth: .infinity).padding(20).accessibilityLabel("店铺一次性邀请二维码"); Text("24 小时内有效，首次设备完成配对后绑定身份。").font(.caption).foregroundStyle(.secondary) }
                }
                if signed != nil { Button("通过隔空投送或文件分享邀请") { shareInvitation() } }
                else { Button("生成一次性邀请") { generate() }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
                if let error { Text(error).foregroundStyle(.red).font(.caption) }
                Section { Text("员工加入时需与你的手机处于可互通 Wi-Fi，双方打开金伴。邀请包含入店凭据，请只分享给对应员工。").font(.caption).foregroundStyle(.secondary) }
            }.paperBackground().navigationTitle("邀请员工").toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
                .sheet(item: $share) { ActivitySheet(items: $0.items) }
        }
    }
    private func generate() {
        do {
            let value = try model.makeInvitation(name: name), data = try JSONEncoder().encode(value)
            signed = value; qr = nil; error = nil
            var components = URLComponents(); components.scheme = "jinban"; components.host = "join"; components.queryItems = [URLQueryItem(name: "invite", value: data.base64EncodedString())]
            guard let text = components.url?.absoluteString else { throw BusinessError.invalid("邀请二维码生成失败。") }
            let filter = CIFilter.qrCodeGenerator(); filter.message = Data(text.utf8); filter.correctionLevel = "M"
            guard let image = filter.outputImage, let cg = CIContext().createCGImage(image.transformed(by: CGAffineTransform(scaleX: 5, y: 5)), from: image.extent.applying(CGAffineTransform(scaleX: 5, y: 5))) else { throw BusinessError.invalid("邀请过大，请使用文件分享。") }
            qr = UIImage(cgImage: cg)
        } catch { self.error = error.localizedDescription }
    }
    private func shareInvitation() {
        do {
            guard let signed else { return }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("店铺邀请-" + UUID().uuidString + ".jinbaninvite")
            try JSONEncoder().encode(signed).write(to: url, options: [.atomic, .completeFileProtection])
            share = SharePayload(items: [url])
        } catch { self.error = error.localizedDescription }
    }
}

struct JoinReviewView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var invitation: SignedInvitation
    @State private var error: String?
    private var card: InvitationCard? { try? invitation.validated() }
    var body: some View {
        NavigationStack {
            Form {
                if let card {
                    Section("核对店铺与身份") { LabeledContent("店铺", value: card.store.name); LabeledContent("员工姓名", value: card.name); LabeledContent("身份", value: "销售人员"); LabeledContent("有效期", value: card.expiresAt.shortDate) }
                    Section { Text("请核对这是店长当面提供或直接分享的邀请。加入后等待与店长设备连接，首次配对完成后即可开单。").font(.caption).foregroundStyle(.secondary) }
                    Button("确认加入此店铺") { do { try model.join(invitation); dismiss() } catch { self.error = error.localizedDescription } }
                } else { Text("邀请无效或已经过期。").foregroundStyle(.red) }
                if let error { Text(error).foregroundStyle(.red).font(.caption) }
            }.paperBackground().navigationTitle("加入店铺").toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
    }
}

struct ScanJoinView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var error = ""
    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                QRScanner { text in
                    guard let url = URL(string: text), url.scheme == "jinban" else { error = "这不是金伴的店铺邀请二维码。"; return }
                    dismiss()
                    Task { @MainActor in try? await Task.sleep(for: .milliseconds(350)); model.importURL(url) }
                } failed: { error = $0 }
                .clipShape(RoundedRectangle(cornerRadius: 20)).frame(maxHeight: 450)
                Text("扫描店长手机上的一次性邀请二维码").font(.subheadline)
                if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.red) }
                Spacer()
            }.padding(22).background(Theme.paper).navigationTitle("扫描店铺邀请")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
    }
}

struct QRScanner: UIViewControllerRepresentable {
    var scanned: (String) -> Void
    var failed: (String) -> Void
    func makeUIViewController(context: Context) -> ScannerController {
        let controller = ScannerController(); controller.scanned = scanned; controller.failed = failed; return controller
    }
    func updateUIViewController(_ controller: ScannerController, context: Context) {}
}
final class ScannerController: UIViewController {
    var scanned: ((String) -> Void)?
    var failed: ((String) -> Void)?
    private let pipeline = CapturePipeline()
    private var preview: AVCaptureVideoPreviewLayer?
    override func viewDidLoad() {
        super.viewDidLoad(); view.backgroundColor = .black
        let layer = AVCaptureVideoPreviewLayer(session: pipeline.capture); layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds; view.layer.addSublayer(layer); preview = layer
        pipeline.scanned = { [weak self] value in DispatchQueue.main.async { self?.scanned?(value) } }
        pipeline.failed = { [weak self] value in DispatchQueue.main.async { self?.failed?(value) } }
        pipeline.start()
    }
    override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); preview?.frame = view.bounds }
    override func viewWillDisappear(_ animated: Bool) { super.viewWillDisappear(animated); pipeline.stop() }
}

/// Session configuration and start/stop are serialized off the main actor.
private final class CapturePipeline: NSObject, AVCaptureMetadataOutputObjectsDelegate {
    let capture = AVCaptureSession()
    private let captureQueue = DispatchQueue(label: "app.jinban.camera")
    var scanned: ((String) -> Void)?
    var failed: ((String) -> Void)?
    private var consumed = false
    func start() {
        AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
            guard let self else { return }
            if !allowed { self.failed?("相机权限未开启，可在系统设置开启，或让店长分享邀请文件。"); return }
            self.captureQueue.async { self.configureCapture() }
        }
    }
    func stop() { captureQueue.async { self.capture.stopRunning() } }
    private func configureCapture() {
        do {
            guard let camera = AVCaptureDevice.default(for: .video) else { throw BusinessError.invalid("当前设备没有可用相机，请导入邀请文件。") }
            let input = try AVCaptureDeviceInput(device: camera), output = AVCaptureMetadataOutput()
            guard capture.canAddInput(input), capture.canAddOutput(output) else { throw BusinessError.invalid("无法启动扫码相机。") }
            capture.beginConfiguration(); capture.addInput(input); capture.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main); output.metadataObjectTypes = [.qr]; capture.commitConfiguration()
            capture.startRunning()
        } catch { failed?(error.localizedDescription) }
    }
    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard !consumed, let code = metadataObjects.first as? AVMetadataMachineReadableCodeObject, let value = code.stringValue else { return }
        consumed = true; scanned?(value)
    }
}
