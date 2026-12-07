import AppKit
import SwiftUI

@main
struct VoAssistInstaller: App {
    var body: some Scene {
        Window("安装旁白助手", id: "install") {
            InstallerView()
                .padding(24)
                .frame(width: 380)
        }
        .windowResizability(.contentSize)
    }
}

private struct InstallerView: View {
    @State private var busy = false
    @State private var installed: URL?
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(installed == nil ? "将旁白助手安装到这台 Mac 的“应用程序”文件夹，安装完成后自动打开。" : "旁白助手已安装到“应用程序”文件夹。")
            HStack {
                Spacer()
                Button("退出") { NSApp.terminate(nil) }
                    .keyboardShortcut(.cancelAction)
                Button(installed != nil ? "打开旁白助手" : busy ? "正在安装…" : "安装") {
                    busy = true
                    Task { await installAndOpen() }
                }
                .keyboardShortcut(.defaultAction)
            }
            .disabled(busy)
        }
        .alert("安装旁白助手", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("好") {}
        } message: { Text(errorMessage ?? "") }
    }

    @MainActor private func installAndOpen() async {
        defer { busy = false }
        do {
            let target: URL
            if let installed { target = installed } else {
                guard let payload = Bundle.main.url(forResource: "VoAssistMac", withExtension: "zip") else {
                    throw CocoaError(.fileNoSuchFile)
                }
                let applications = try FileManager.default.url(for: .applicationDirectory, in: .localDomainMask, appropriateFor: nil, create: false)
                target = try await Task.detached { try installAssistant(payload, in: applications) }.value
                installed = target
            }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.createsNewApplicationInstance = true
            _ = try await NSWorkspace.shared.openApplication(at: target, configuration: configuration)
            NSApp.terminate(nil)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
