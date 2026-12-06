import AVFoundation
import SwiftUI

@main
struct VoAssistMacApp: App {
    var body: some Scene {
        Window("旁白助手", id: "settings") {
            MacSettings()
                .padding(24)
                .frame(width: 420)
        }
        .windowResizability(.contentSize)
    }
}

private struct MacSettings: View {
    private let scheme = VoiceScheme.defaultTingting
    @State private var boost = 1.0
    @State private var canEdit = false
    @State private var error: String?
    @State private var preview = AVSpeechSynthesizer()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(scheme.name).font(.title2)
            Text("在“旁白实用工具”的“语音”中选择这个方案。婷婷读中文，Samantha 读英文。")
            HStack {
                Slider(value: Binding(get: { boost }, set: saveBoost),
                       in: VoiceScheme.boostRange, step: 0.1) { Text("语速加倍") }
                    .accessibilityLabel("语速加倍")
                    .accessibilityValue(Text("\(boost.formatted()) 倍"))
                    .disabled(!canEdit)
                Text("\(boost.formatted()) 倍").monospacedDigit().accessibilityHidden(true)
            }
            Button("试听当前方案") {
                // macOS prefixes the provider's identifier with the extension bundle ID in the system list.
                let id = scheme.providerIdentifier
                guard let voice = AVSpeechSynthesisVoice.speechVoices().first(where: {
                    $0.identifier == id || $0.identifier.hasSuffix("." + id)
                }) else {
                    error = "系统还没有列出这个声音，请稍后再试。"
                    return
                }
                preview.stopSpeaking(at: .immediate)
                let phrase = AVSpeechUtterance(string: "请打开 Finder，然后按 Return。")
                phrase.voice = voice
                preview.speak(phrase)
            }
        }
        .onAppear {
            if SharedStore.container != nil,
               let saved = VoiceScheme.loadIfOpen()?.first(where: { $0.id == scheme.id }) {
                boost = saved.boost
                canEdit = true
            } else {
                canEdit = false
                error = "无法读取共享方案。请确认主程序和语音扩展使用同一团队签名和 App Group。"
            }
            AVSpeechSynthesisProviderVoice.updateSpeechVoices()
            if CommandLine.arguments.contains("-autotest") {
                ExtensionProbe.run(text: "请打开 Finder，然后按 Return。", scheme: scheme) { result in
                    print(result.lines.joined(separator: "\n"))
                    exit(result.ok ? 0 : 1)
                }
            }
        }
        .onDisappear { preview.stopSpeaking(at: .immediate) }
        .alert("旁白助手", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func saveBoost(_ value: Double) {
        if VoiceScheme.saveBoost(value, for: scheme.id) {
            boost = value
        } else {
            error = "语速保存失败，请检查共享方案是否可写。"
        }
    }
}
