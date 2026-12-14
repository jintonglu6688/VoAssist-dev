import SwiftUI
import AppKit

final class InstallerDelegate: NSObject, NSApplicationDelegate {
    var installing = false
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        installing ? .terminateCancel : .terminateNow
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !installing }
}

@main struct VoAssistInstaller: App {
    @NSApplicationDelegateAdaptor(InstallerDelegate.self) private var delegate
    @State private var busy = false
    @State private var status = L10n.text("将旁白助手安装到“应用程序”，保留已有方案和朗读修正规则。")
    @State private var failed = false
    @State private var complete = false

    var body: some Scene {
        Window(L10n.text("安装旁白助手"), id: "installer") {
            VStack(alignment: .leading, spacing: 18) {
                Text(L10n.text("安装旁白助手")).font(.title2)
                Text(L10n.text("更新时会自动退出旧助手并停止其语音服务。请先保存正在编辑的方案。"))
                if busy { ProgressView().controlSize(.small).accessibilityLabel(Text(status)) }
                Text(status).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
                HStack {
                    Spacer()
                    Button(L10n.text("退出")) { NSApplication.shared.terminate(nil) }.disabled(busy)
                    if !complete {
                        Button(failed ? L10n.text("重试") : L10n.text("安装或更新")) { confirm() }
                            .disabled(busy).keyboardShortcut(.defaultAction)
                    }
                }
            }
            .padding(24).frame(width: 440)
            .interactiveDismissDisabled(busy)
        }
        .windowResizability(.contentSize)
    }

    @MainActor private func confirm() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.text("请先将旁白切换到系统内置语音")
        alert.informativeText = L10n.text("安装程序将停止旁白助手的所有语音服务并退出旧助手。请先将旁白切换到系统内置语音，并保存正在编辑的方案；准备好后点击“确定”继续。点击“取消”不会停止服务或修改应用。")
        alert.addButton(withTitle: L10n.text("确定"))
        alert.addButton(withTitle: L10n.text("取消"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        busy = true; failed = false; delegate.installing = true
        status = L10n.text("检查安装包…")
        let bundle = Bundle.main.bundleURL
        let payload = bundle.appendingPathComponent("Contents/Resources/旁白助手.app")
        Task {
            do {
                let target = try await Task.detached {
                    try InstallationRuntime.command("/usr/bin/codesign", ["--verify", "--deep", "--strict", bundle.path])
                    let team = try InstallationRuntime.team(bundle)
                    let progress: (String) -> Void = { message in
                        DispatchQueue.main.async {
                            status = message
                            NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested,
                                userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
                        }
                    }
                    return try AssistantInstallation.install(payload: payload, applications: URL(fileURLWithPath: "/Applications"),
                        verify: { try InstallationRuntime.verify($0, layout: $1, expectedTeam: team) },
                        stop: { try InstallationRuntime.stop(app: $0, status: progress) }, status: progress)
                }.value
                status = L10n.text("启动新版助手…")
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.createsNewApplicationInstance = true
                configuration.arguments = ["--voassist-refresh-service-registration"]
                try await NSWorkspace.shared.openApplication(at: target, configuration: configuration)
                status = L10n.text("安装完成，已启动旁白助手。可以退出安装程序并推出镜像。")
                complete = true
            } catch {
                failed = true
                status = L10n.text("安装未完成：\(error.localizedDescription)")
            }
            busy = false; delegate.installing = false
        }
    }
}
