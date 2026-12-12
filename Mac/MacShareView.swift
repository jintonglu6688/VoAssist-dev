import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct MacShareView: View {
    let didImport: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var kind = ExportKind.all
    @State private var shareFile: ShareFile?
    @State private var busy = false
    @State private var notice: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.text("分享与导入")).font(.title2).accessibilityAddTraits(.isHeader)
            Picker(L10n.text("导出内容"), selection: $kind) {
                ForEach(ExportKind.allCases) { Text(L10n.lookup($0.rawValue)).tag($0) }
            }
            AdaptiveActions {
                Button(L10n.text("复制为文字")) {
                    do {
                        let file = try export()
                        NSPasteboard.general.clearContents()
                        notice = NSPasteboard.general.setString(file.text, forType: .string) ? L10n.text("已复制。") : L10n.text("无法写入剪贴板。")
                    } catch { notice = error.localizedDescription }
                }
                Button(L10n.text("保存文件…")) { Task { await saveFile() } }
                if let shareFile {
                    ShareLink(item: shareFile, preview: SharePreview(shareFile.name)) { Text(L10n.text("分享文件")) }
                }
            }
            Divider()
            AdaptiveActions {
                Button(L10n.text("从剪贴板导入")) {
                    Task { await importText(NSPasteboard.general.string(forType: .string) ?? "") }
                }
                Button(L10n.text("从文件导入…")) { Task { await openFile() } }
            }.disabled(busy)
            HStack {
                Spacer()
                Button(L10n.text("完成")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(24).frame(width: L10n.locale.languageCode == "en" ? 560 : 440)
        .onAppear { shareFile = try? export() }
        .onChange(of: kind) { _ in shareFile = try? export() }
        .alert(L10n.text("分享与导入"), isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button(L10n.text("好")) { notice = nil }
        } message: { Text(notice ?? "") }
    }

    private func export() throws -> ShareFile {
        let schemes = kind == .rules ? [] : VoiceScheme.loadIfOpen()
        let rules = kind == .schemes ? [] : RuleBook.loadRulesIfOpen()
        guard let schemes else { throw VoiceScheme.EditError.unreadable }
        guard let rules else { throw RuleBook.EditError.changed }
        let text = ShareBundle(schemes: kind == .rules ? nil : schemes, rules: kind == .schemes ? nil : rules).portableText()
        return ShareFile(text: text, name: kind.fileName)
    }

    @MainActor private func saveFile() async {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.voassist]
        panel.nameFieldStringValue = kind.fileName + ".voassist"
        guard await panel.begin() == .OK, let url = panel.url else { return }
        do { try export().text.write(to: url, atomically: true, encoding: .utf8) }
        catch { notice = error.localizedDescription }
    }

    @MainActor private func openFile() async {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.voassist, .json, .plainText]
        guard await panel.begin() == .OK, let url = panel.url else { return }
        do { await importText(try Self.read(url)) }
        catch { notice = error.localizedDescription }
    }

    static func read(_ url: URL) throws -> String {
        guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try String(contentsOf: url, encoding: .utf8)
    }

    @MainActor private func importText(_ text: String) async {
        busy = true
        defer { busy = false }
        do {
            notice = try await Self.apply(text, didImport: didImport)
            shareFile = try? export()
        } catch { notice = error.localizedDescription }
    }

    @MainActor static func apply(_ text: String, didImport: (Int) -> Void) async throws -> String {
        guard let bundle = ShareBundle.parse(text) else { return L10n.text("无法识别旁白助手的方案或规则。") }
        var voices: [VoiceEntry] = []
        if let schemes = bundle.schemes, !schemes.isEmpty {
            let catalog = await withCheckedContinuation { continuation in
                ExtensionProbe.usableVoices { continuation.resume(returning: $0) }
            }
            guard let catalog, !catalog.isEmpty else { return L10n.text("暂时读不到本机声音，请稍后重试。") }
            voices = catalog
        }
        let (result, missing) = try bundle.importOnMac(voices: voices)
        didImport(result.addedSchemes)
        var summary: [String] = []
        if let schemes = bundle.schemes {
            summary.append(L10n.text("已导入 \(result.addedSchemes) 个方案。"))
            if schemes.count > result.addedSchemes { summary.append(L10n.text("已跳过非苹果主语音的方案。")) }
        }
        if bundle.rules != nil { summary.append(L10n.text("已导入 \(result.addedRules) 条规则，跳过 \(result.skippedRules) 条重复规则。")) }
        if !missing.isEmpty { summary.append(L10n.text("本机缺少声音 \(missing.joined(separator: "、"))，请在方案中重新选择可用声音。")) }
        return summary.joined(separator: "\n")
    }
}
