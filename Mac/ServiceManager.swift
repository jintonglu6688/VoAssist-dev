import AppKit
import ServiceManagement
import SwiftUI

@MainActor final class SpeechServiceManager: ObservableObject {
    static let shared = SpeechServiceManager()
    @Published private(set) var status = "尚未检查"
    @Published private(set) var message: String?
    @Published private(set) var busy = false
    @Published private(set) var canEnable = false
    @Published private(set) var canRestart = false
    @Published private(set) var canUninstall = false
    private var agent: SMAppService { SMAppService.agent(plistName: SpeechServiceIdentity.plist) }
    private let disabledKey = "speechServiceExplicitlyDisabled"
    private var restartID: UUID?

    private var missingServiceFiles: [String] {
        let files = FileManager.default
        let required = [
            "Contents/Library/LaunchAgents/" + SpeechServiceIdentity.plist,
            "Contents/Library/VoAssistSpeech/VoAssistSpeechService",
            "Contents/Library/VoAssistSpeech/TTSService.swift"
        ]
        return required.filter { !files.isReadableFile(atPath: Bundle.main.bundleURL.appendingPathComponent($0).path) }
    }

    func refresh() {
        canEnable = false
        let registration = agent.status
        canUninstall = registration == .enabled || registration == .requiresApproval
        canRestart = registration == .enabled && missingServiceFiles.isEmpty
        guard missingServiceFiles.isEmpty else { status = "服务文件缺失，请重新安装完整 App"; return }
        switch registration {
        case .enabled: status = "已启用"
        case .requiresApproval: status = "等待系统允许后台运行"
        case .notRegistered: status = "未启用"; canEnable = true
        case .notFound: status = "系统尚未找到服务注册记录，请启用服务"; canEnable = true
        @unknown default: status = "未知状态"
        }
    }
    func ensureRegistered() {
        refresh()
        guard !UserDefaults.standard.bool(forKey: disabledKey), missingServiceFiles.isEmpty else { return }
        // 首次安装时，系统也可能返回 notFound；这不表示 App 内缺少文件。
        switch agent.status {
        case .notRegistered, .notFound: enable()
        default: break
        }
    }
    func enable() {
        guard !busy else { return }
        let missing = missingServiceFiles
        guard missing.isEmpty else {
            message = "缺少服务文件：" + missing.joined(separator: "、")
            refresh(); return
        }
        busy = true; defer { busy = false; refresh() }
        do {
            if agent.status != .enabled && agent.status != .requiresApproval { try agent.register() }
            UserDefaults.standard.set(false, forKey: disabledKey)
            message = agent.status == .requiresApproval ? "请在系统设置的“登录项与扩展”中允许旁白助手后台运行。" : nil
        } catch {
            let failure = error as NSError
            message = "无法启用后台语音服务：\(failure.localizedDescription)（\(failure.domain)，\(failure.code)）"
        }
    }
    func openSettings() { SMAppService.openSystemSettingsLoginItems() }
    func restart() {
        guard !busy else { return }
        refresh()
        guard canRestart else { return }
        busy = true
        let operation = UUID()
        restartID = operation
        let connection = NSXPCConnection(machServiceName: SpeechServiceIdentity.name)
        connection.remoteObjectInterface = NSXPCInterface(with: SpeechRendering.self); connection.resume()
        let finish: (String?) -> Void = { error in
            Task { @MainActor in
                guard self.restartID == operation else { return }
                self.restartID = nil
                self.message = error; self.busy = false; self.refresh(); connection.invalidate()
            }
        }
        let proxy = connection.remoteObjectProxyWithErrorHandler { finish($0.localizedDescription) } as? SpeechRendering
        proxy?.restart { finish("语音引擎已重启，下一次朗读会重新加载声音。") }
        DispatchQueue.main.asyncAfter(deadline: .now()+5) {
            if self.restartID == operation { finish("服务未响应，请停用后重新启用。") }
        }
    }
    func uninstall() async {
        guard !busy else { return }
        refresh()
        guard canUninstall else { return }
        busy = true; defer { busy = false; refresh() }
        do {
            // launchd 注销会结束服务，脚本的 stdin 随之关闭；脚本收到 EOF 后自行退出。
            try await agent.unregister()
            UserDefaults.standard.set(true, forKey: disabledKey)
            message = "后台服务已卸载。方案和规则已保留；现在可退出助手并将 App 移到废纸篓。"
        } catch { message = "卸载后台服务失败：\(error.localizedDescription)" }
    }
}

struct SpeechServiceSettings: View {
    @ObservedObject private var manager = SpeechServiceManager.shared
    @State private var confirmUninstall = false
    var body: some View {
        Form {
            LabeledContent("后台语音服务", value: manager.status)
            Text("关闭助手窗口后，旁白仍可使用语音服务。新增系统声音需要本机 Swift 工具链。")
                .font(.callout)
            HStack {
                Button("启用服务") { manager.enable() }
                    .disabled(!manager.canEnable)
                Button("重启语音引擎") { manager.restart() }
                    .disabled(!manager.canRestart)
                Button("系统后台设置") { manager.openSettings() }
            }.disabled(manager.busy)
            Button("停用并卸载后台服务…", role: .destructive) { confirmUninstall = true }
                .disabled(manager.busy || !manager.canUninstall)
                .confirmationDialog("卸载后台语音服务？", isPresented: $confirmUninstall) {
                    Button("卸载服务", role: .destructive) { Task { await manager.uninstall() } }
                } message: { Text("请先在旁白实用工具中切换到其他声音。卸载将停止朗读，保留方案和规则。") }
            if let message = manager.message { Text(message).textSelection(.enabled) }
        }
        .padding()
        .onAppear { manager.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in manager.refresh() }
    }
}
