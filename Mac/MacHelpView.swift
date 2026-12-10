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
                SpeechServiceSettings().tabItem { Text(L10n.text("后台服务")) }
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(L10n.text("语音方案")).font(.headline).accessibilityAddTraits(.isHeader)
                        Text(L10n.text("主语音必选；副语音 1 和副语音 2 独立可选，可以都不使用，也可以只使用其中一个。已选语音的语言大类不能重复，简体中文、繁体中文和粤语视为同一种语言。"))
                        Text(L10n.text("更换主语音时，重复的副语音会自动设为“不使用”，并弹框通知。两个副语音重复时，会询问是否清除另一个；选“是”保留当前选择，选“否”将当前副语音设为“不使用”。副语音与主语音重复时，当前副语音会设为“不使用”，并弹框提示。保存时还会检查主语音及语言重复情况。"))
                        Text(L10n.text("朗读会先将文字分为拉丁文字、非拉丁文字和数字，再按文字片段检测语言、匹配已选语音。未匹配的拉丁文字优先使用方案中的英语语音，否则使用主语音；其他未匹配文字和数字使用主语音。文件名、网址内部的点不会按句末停顿处理。"))
                        Text(L10n.text("在“旁白实用工具 → 语音”的对应语言中选择方案。中文方案也会出现在普通话、台湾国语和粤语列表中。更换主语音的语言后，可能需要在新的语言列表中重新选择方案。"))
                        Text(L10n.text("语速与试听")).font(.headline).accessibilityAddTraits(.isHeader)
                        Text(L10n.text("主窗口只显示已配置语音的语速滑块，调整在下一句生效。编辑方案时可以分别选择和试听语音、调整数字读法、音量平衡及朗读修正规则开关。默认试听文字支持中文、英文和日文，其他语言请自行输入；方案试听会尽量包含已配置的这三种语言，并保留数字供测试。"))
                        Text(L10n.text("朗读修正规则按表格从上到下执行，可上移或下移规则，并输入例句检查读法。方案中的“使用朗读修正规则”决定是否应用这些规则。"))
                        Text(L10n.text("后台服务管理")).font(.headline).accessibilityAddTraits(.isHeader)
                        Text(L10n.text("在“后台服务”页查看状态并管理服务。点“启用服务”后，如显示等待系统允许，请点“系统后台设置”，允许旁白助手后台运行，再回到助手查看状态。"))
                        Text(L10n.text("关闭窗口或退出助手不会停用后台服务，旁白仍可使用方案。手动停用后，需要再次点击“启用服务”，不会因重新打开助手而自动启用。"))
                        Text(L10n.text("声音异常或需要重新加载时，可点“重启语音引擎”，下一次朗读会重新加载声音。如果服务未响应，可先切换到系统语音，再停用并重新启用服务。"))
                        Text(L10n.text("推荐使用 DMG 中的“安装旁白助手”更新。先将旁白切换到系统内置语音，并在安装提示中点击“确定”；安装器会显示进度，自动停止旧服务、退出助手并替换应用，保留方案和规则。手动替换或删除 App 时，仍须先切换系统语音、停用后台服务并退出旧版进程。"))
                        Text(L10n.text("停用后台服务不代表所有由系统管理的语音扩展或 XPC 进程都会立即退出；后台服务状态不表示这些进程是否仍驻留。"))
                    }.padding()
                }.tabItem { Text(L10n.text("使用说明")) }
                Form {
                    Toggle(L10n.text("记录诊断日志"), isOn: Binding(get: { settings.isLogging(at: now) }, set: { on in
                        update { $0.logUntil = on ? Date().addingTimeInterval(DiagnosticLog.duration) : nil; $0.logSpeech = false }
                    }))
                    Toggle(L10n.text("记录朗读内容"), isOn: Binding(get: { settings.isLogging(at: now) && settings.logSpeech }, set: { on in
                        update { $0.logSpeech = on && $0.isLogging() }
                    })).disabled(!settings.isLogging(at: now))
                    Text(L10n.text("日志保存在本机，一小时后自动停止。默认只记录朗读字数。")).font(.callout)
                    HStack {
                        Button(L10n.text("保存日志…")) { Task { await saveReport() } }
                        ShareLink(item: DiagnosticFile { try await Self.report() }, preview: SharePreview(L10n.text("旁白助手日志"))) {
                            Text(L10n.text("分享日志"))
                        }
                        Button(L10n.text("清空日志")) {
                            busy = true
                            ExtensionProbe.clearDiagnosticLog { ok in
                                DispatchQueue.main.async {
                                    busy = false
                                    message = ok ? L10n.text("日志已清空。") : L10n.text("无法连接语音扩展。")
                                }
                            }
                        }
                    }.disabled(busy)
                }.padding().tabItem { Text(L10n.text("诊断日志")) }
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(L10n.text("旁白助手使用 Bill Cox 的 Sonic 语音变速库，按 Apache 2.0 许可证发布。"))
                        Text(Bundle.main.url(forResource: "LICENSE", withExtension: nil).flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? L10n.text("找不到许可证文件。"))
                            .font(.footnote.monospaced()).textSelection(.enabled)
                    }.padding()
                }.tabItem { Text(L10n.text("开源许可")) }
            }
            Button(L10n.text("完成")) { dismiss() }.keyboardShortcut(.cancelAction)
        }
        .padding(20).frame(width: L10n.locale.languageCode == "en" ? 720 : 520, height: 440)
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { date in now = date }
        .alert(L10n.text("诊断日志"), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button(L10n.text("好")) { message = nil }
        } message: { Text(message ?? "") }
    }

    private func update(_ change: (inout BoostSettings) -> Void) {
        if !BoostSettings.update(change) { message = L10n.text("无法保存诊断设置。") }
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
