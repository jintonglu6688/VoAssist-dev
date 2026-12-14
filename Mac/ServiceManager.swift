import AppKit
import ServiceManagement
import SwiftUI

@MainActor final class SpeechServiceManager: ObservableObject {
    static let shared = SpeechServiceManager()
    @Published private(set) var status = L10n.text("尚未检查")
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
        guard missingServiceFiles.isEmpty else { status = L10n.text("服务文件缺失，请重新安装完整 App"); return }
        switch registration {
        case .enabled: status = L10n.text("已启用")
        case .requiresApproval: status = L10n.text("等待系统允许后台运行")
        case .notRegistered: status = L10n.text("未启用"); canEnable = true
        case .notFound: status = L10n.text("系统尚未找到服务注册记录，请启用服务"); canEnable = true
        @unknown default: status = L10n.text("未知状态")
        }
    }
    private var checkedInstallation = false
    func startAfterLaunch() {
        guard !checkedInstallation else { return }
        checkedInstallation = true
        guard CommandLine.arguments.contains("--voassist-refresh-service-registration"),
              !UserDefaults.standard.bool(forKey: disabledKey) else { ensureRegistered(); return }
        // 安装器 bootout 后重新建立与新版路径的注册；尊重用户主动停用的设置。
        busy = true
        Task {
            do {
                if agent.status == .enabled || agent.status == .requiresApproval { try await agent.unregister() }
                try agent.register()
                message = agent.status == .requiresApproval ? L10n.text("请在系统设置的“登录项与扩展”中允许旁白助手后台运行。") : nil
            } catch {
                message = L10n.text("无法启用后台语音服务：\((error as NSError).localizedDescription)（\((error as NSError).domain)，\((error as NSError).code)）")
            }
            busy = false; refresh()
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
            message = L10n.text("缺少服务文件：") + missing.joined(separator: "、")
            refresh(); return
        }
        busy = true; defer { busy = false; refresh() }
        do {
            if agent.status != .enabled && agent.status != .requiresApproval { try agent.register() }
            UserDefaults.standard.set(false, forKey: disabledKey)
            message = agent.status == .requiresApproval ? L10n.text("请在系统设置的“登录项与扩展”中允许旁白助手后台运行。") : nil
        } catch {
            let failure = error as NSError
            message = L10n.text("无法启用后台语音服务：\(failure.localizedDescription)（\(failure.domain)，\(failure.code)）")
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
        proxy?.restart { finish(L10n.text("语音引擎已重启，下一次朗读会重新加载声音。")) }
        DispatchQueue.main.asyncAfter(deadline: .now()+5) {
            if self.restartID == operation { finish(L10n.text("服务未响应，请停用后重新启用。")) }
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
            message = L10n.text("后台服务已停用并卸载，方案和规则已保留。退出助手后可更新或删除 App；更新后请重新启用服务。")
        } catch { message = L10n.text("卸载后台服务失败：\(error.localizedDescription)") }
    }
}

struct SpeechServiceSettings: View {
    @ObservedObject private var manager = SpeechServiceManager.shared
    @State private var confirmUninstall = false
    var body: some View {
        ScrollView {
        Form {
            LabeledContent(L10n.text("后台语音服务"), value: manager.status)
            Text(L10n.text("关闭窗口或退出助手不会停用服务。使用 DMG 中的安装器更新时，先切换到系统内置语音并确认，安装器会自动停止服务。手动替换或删除 App 前，请先停用并卸载后台服务。"))
                .font(.callout)
            AdaptiveActions {
                Button(L10n.text("启用服务")) { manager.enable() }
                    .disabled(!manager.canEnable)
                Button(L10n.text("重启语音引擎")) { manager.restart() }
                    .disabled(!manager.canRestart)
                Button(L10n.text("系统后台设置")) { manager.openSettings() }
            }.disabled(manager.busy)
            Button(L10n.text("停用并卸载后台服务…"), role: .destructive) { confirmUninstall = true }
                .disabled(manager.busy || !manager.canUninstall)
                .confirmationDialog(L10n.text("卸载后台语音服务？"), isPresented: $confirmUninstall) {
                    Button(L10n.text("卸载服务"), role: .destructive) { Task { await manager.uninstall() } }
                } message: { Text(L10n.text("请先在旁白实用工具中切换到其他声音。卸载将停止朗读，保留方案和规则。")) }
            if let message = manager.message { Text(message).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
        }
        .padding()
        }
        .onAppear { manager.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in manager.refresh() }
    }
}
