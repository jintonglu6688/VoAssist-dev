import AVFoundation
import SwiftUI

@main
struct VoAssistMacApp: App {
    var body: some Scene {
        Window("旁白助手", id: "settings") {
            MacSettings()
                .padding(24)
                .frame(width: 460)
        }
        .windowResizability(.contentSize)
    }
}

private struct MacSettings: View {
    @State private var schemes: [VoiceScheme] = []
    @SceneStorage("settingsScheme") private var selection = VoiceScheme.defaultTingting.id.uuidString
    @State private var creating = false
    @State private var error: String?
    @State private var preview = AVSpeechSynthesizer()

    private var selected: VoiceScheme? { schemes.first { $0.id.uuidString == selection } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("语音方案")
                Menu(selected?.name ?? "请选择") {
                    Picker("语音方案", selection: $selection) {
                        ForEach(schemes) { Text($0.name).tag($0.id.uuidString) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                .accessibilityLabel(Text("语音方案，\(selected?.name ?? "未选择")"))
                Button("新建方案…") {
                    preview.stopSpeaking(at: .immediate)
                    creating = true
                }
                .keyboardShortcut("n", modifiers: .command)
            }
            if let selected {
                Text([selected.main.name, selected.secondary?.name].compactMap { $0 }.joined(separator: " + "))
                BoostSlider(title: "中文语速", value: rateBinding(selected, .main))
                if selected.secondary != nil {
                    BoostSlider(title: "英文语速", value: rateBinding(selected, .other))
                }
                Button("试听当前方案") { play(selected) }
            }
            Text("在“旁白实用工具”的“语音”中选择用于朗读的方案。")
                .font(.callout)
        }
        .onAppear {
            reload()
            AVSpeechSynthesisProviderVoice.updateSpeechVoices()
            if CommandLine.arguments.contains("-autotest") {
                ExtensionProbe.run(text: NewSchemeView.sample, scheme: .defaultTingting) { result in
                    print(result.lines.joined(separator: "\n"))
                    exit(result.ok ? 0 : 1)
                }
            }
        }
        .onDisappear { preview.stopSpeaking(at: .immediate) }
        .onChange(of: selection) { _ in preview.stopSpeaking(at: .immediate) }
        .sheet(isPresented: $creating) {
            NewSchemeView { scheme in
                schemes = try VoiceScheme.add(scheme)
                selection = scheme.id.uuidString
                AVSpeechSynthesisProviderVoice.updateSpeechVoices()
            }
        }
        .alert("旁白助手", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func rateBinding(_ scheme: VoiceScheme, _ voice: RunVoice) -> Binding<Double> {
        Binding(get: { scheme.boost(for: voice) }, set: { value in
            if VoiceScheme.saveBoost(value, for: scheme.id, voice: voice) {
                reload()
            } else {
                error = "语速保存失败，请检查共享方案是否可写。"
            }
        })
    }

    private func reload() {
        guard SharedStore.container != nil, let list = VoiceScheme.loadIfOpen() else {
            error = "无法读取共享方案，请确认应用有权限访问 App Group。"
            return
        }
        schemes = list
        if selected == nil, let first = list.first { selection = first.id.uuidString }
    }

    private func play(_ scheme: VoiceScheme) {
        let id = scheme.providerIdentifier
        guard let voice = AVSpeechSynthesisVoice.speechVoices().first(where: {
            $0.identifier == id || $0.identifier.hasSuffix("." + id)
        }) else {
            error = "系统正在更新声音列表，请稍后再试听。"
            return
        }
        preview.stopSpeaking(at: .immediate)
        let phrase = AVSpeechUtterance(string: NewSchemeView.sample)
        phrase.voice = voice
        preview.speak(phrase)
    }
}

struct BoostSlider: View {
    let title: String
    @Binding var value: Double

    var body: some View {
        HStack {
            Slider(value: $value, in: VoiceScheme.boostRange, step: 0.1) { Text(title) }
                .accessibilityLabel(Text(title))
                .accessibilityValue(Text("\(value.formatted()) 倍"))
            Text("\(value.formatted()) 倍").monospacedDigit().accessibilityHidden(true)
        }
    }
}
