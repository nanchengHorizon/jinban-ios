import SwiftUI
import AppIntents
import JinbanCore

@main struct JinbanApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .tint(Theme.green)
                .preferredColorScheme(.light)
                .onOpenURL { model.importURL($0) }
                .onChange(of: phase) { _, value in
                    if value == .active { model.activate(true) }
                    else if value == .background { model.activate(false) }
                }
                .task { if phase == .active { model.activate(true) }; JinbanShortcuts.updateAppShortcutParameters() }
        }
    }
}

@MainActor @Observable final class IntentRoute {
    static let shared = IntentRoute()
    var requested: String?
}
struct NewQuoteIntent: AppIntent {
    static var title: LocalizedStringResource = "新建黄金报价"
    static var description = IntentDescription("打开金伴新建报价。不会自动完结订单或发送客户数据。")
    static var openAppWhenRun = true
    func perform() async throws -> some IntentResult {
        await MainActor.run { IntentRoute.shared.requested = "quote" }
        return .result()
    }
}
struct OpenSyncIntent: AppIntent {
    static var title: LocalizedStringResource = "查看待同步订单"
    static var openAppWhenRun = true
    func perform() async throws -> some IntentResult {
        await MainActor.run { IntentRoute.shared.requested = "sync" }
        return .result()
    }
}
struct JinbanShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: NewQuoteIntent(), phrases: ["使用\(.applicationName)新建黄金报价"], shortTitle: "新建报价", systemImageName: "square.and.pencil")
        AppShortcut(intent: OpenSyncIntent(), phrases: ["使用\(.applicationName)查看待同步订单"], shortTitle: "待同步订单", systemImageName: "arrow.triangle.2.circlepath")
    }
}
