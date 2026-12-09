import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct MacHelpView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var settings = BoostSettings.load()
    @State private var now = Date()
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .trailing) {
            TabView {
                SpeechServiceSettings().tabItem { Text("后台服务") }
                VStack(alignment: .leading, spacing: 12) {
                    Text("1. 新建语音方案，选择主声音，并按需添加副声音和第三声音。同一方案的声音语言不能重复。")
                    Text("2. 打开“旁白实用工具 → 语音”，在对应语言中选择这个方案。中文方案也会出现在普通话、台湾国语和粤语列表中。")
                    Text("3. 主窗口的语速滑块在下一句生效。编辑窗口可以调整声音和数字读法，在不同旁白语速下试听后保存。")
                    Text("4. 朗读修正规则按表格从上到下执行。可以选中规则后上移或下移，输入例句检查读法。")
                }
                .padding().tabItem { Text("使用说明") }
                Form {
                    Toggle("记录诊断日志", isOn: Binding(get: { settings.isLogging(at: now) }, set: { on in
                        update { $0.logUntil = on ? Date().addingTimeInterval(DiagnosticLog.duration) : nil; $0.logSpeech = false }
                    }))
                    Toggle("记录朗读内容", isOn: Binding(get: { settings.isLogging(at: now) && settings.logSpeech }, set: { on in
                        update { $0.logSpeech = on && $0.isLogging() }
                    })).disabled(!settings.isLogging(at: now))
                    Text("日志保存在本机，一小时后自动停止。默认只记录朗读字数。").font(.callout)
                    HStack {
                        Button("保存日志…") { Task { await saveReport() } }
                        ShareLink(item: DiagnosticFile { try await Self.report() }, preview: SharePreview("旁白助手日志")) {
                            Text("分享日志")
                        }
                        Button("清空日志") {
                            busy = true
                            ExtensionProbe.clearDiagnosticLog { ok in
                                DispatchQueue.main.async {
                                    busy = false
                                    message = ok ? "日志已清空。" : "无法连接语音扩展。"
                                }
                            }
                        }
                    }.disabled(busy)
                }.padding().tabItem { Text("诊断日志") }
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("旁白助手使用 Bill Cox 的 Sonic 语音变速库，按 Apache 2.0 许可证发布。")
                        Text(Bundle.main.url(forResource: "LICENSE", withExtension: nil).flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "找不到许可证文件。")
                            .font(.footnote.monospaced()).textSelection(.enabled)
                    }.padding()
                }.tabItem { Text("开源许可") }
            }
            Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
        }
        .padding(20).frame(width: 520, height: 330)
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { date in now = date }
        .alert("诊断日志", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好") { message = nil }
        } message: { Text(message ?? "") }
    }

    private func update(_ change: (inout BoostSettings) -> Void) {
        if !BoostSettings.update(change) { message = "无法保存诊断设置。" }
        settings = BoostSettings.load()
        now = Date()
    }

    @MainActor private func saveReport() async {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "旁白助手日志.txt"
        guard await panel.begin() == .OK, let url = panel.url else { return }
        busy = true
        defer { busy = false }
        do {
            let text = try await Self.report()
            try text.write(to: url, atomically: true, encoding: .utf8)
        } catch { message = error.localizedDescription }
    }

    @MainActor private static func report() async throws -> String {
        guard let log = await ExtensionProbe.diagnosticLog() else {
            throw NSError(domain: "VoAssist.Diagnostics", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法读取语音扩展日志。"])
        }
        let settings = BoostSettings.load()
        let rules = RuleBook.loadRules()
        let voices = await withCheckedContinuation { continuation in
            ExtensionProbe.usableVoices { continuation.resume(returning: $0 ?? []) }
        }
        return [
            "旁白助手日志，\(Date().formatted())",
            DiagnosticLog.processDescription,
            "旁白：\(NSWorkspace.shared.isVoiceOverEnabled ? "开" : "关")；记录朗读内容：\(settings.isLogging() && settings.logSpeech ? "开" : "关")",
            "已启用规则：\(rules.filter(\.enabled).count) / \(rules.count)",
            "扩展可用声音：\(voices.map(\.id).joined(separator: ", "))",
            "语速曲线：\(settings.effectiveRateMap.points)",
            ShareBundle(schemes: VoiceScheme.load(), rules: nil).text(),
            log.isEmpty ? "（没有记录）" : log
        ].joined(separator: "\n")
    }
}
