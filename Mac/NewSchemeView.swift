import AVFoundation
import SwiftUI

struct NewSchemeView: View {
    static let sample = "请打开 Finder 窗口，然后按 Return 确认。"

    let save: (VoiceScheme) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var nameFocused: Bool
    @State private var name = ""
    @State private var mainVoices: [VoiceEntry] = []
    @State private var secondaryVoices: [VoiceEntry] = []
    @State private var main: VoiceEntry?
    @State private var secondary: VoiceEntry?
    @State private var boost = 1.0
    @State private var englishBoost = 1.0
    @State private var loading = true
    @State private var previewing = false
    @State private var previewTask: Task<Void, Never>?
    @State private var player: AVAudioPlayer?
    @State private var error: String?

    private var draft: VoiceScheme? {
        guard let main, let secondary else { return nil }
        var scheme = VoiceScheme(name: name, main: main, secondary: secondary)
        scheme.boost = boost
        scheme.secondaryBoost = englishBoost
        return scheme
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("新建双语方案").font(.title2).accessibilityAddTraits(.isHeader)
            Form {
                TextField("方案名称", text: $name).focused($nameFocused)
                if main != nil && secondary != nil {
                    voicePicker("中文主声音", selection: $main, choices: mainVoices)
                    voicePicker("英文副声音", selection: $secondary, choices: secondaryVoices)
                } else if loading {
                    ProgressView("正在读取可用声音…").controlSize(.small)
                } else {
                    Text("未能取得可用的中文和英文声音。")
                    Button("重新读取声音") { loadVoices() }
                }
                BoostSlider(title: "中文语速", value: $boost)
                BoostSlider(title: "英文语速", value: $englishBoost)
            }
            HStack {
                Button(previewing ? "正在合成…" : "试听此方案") { if let draft { play(draft) } }
                    .disabled(main == nil || secondary == nil || previewing)
                Spacer()
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    guard let draft else { return }
                    do {
                        try save(draft)
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(main == nil || secondary == nil || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 460)
        .onAppear { nameFocused = true; loadVoices() }
        .onChange(of: main) { _ in stopPreview() }
        .onChange(of: secondary) { _ in stopPreview() }
        .onChange(of: boost) { _ in stopPreview() }
        .onChange(of: englishBoost) { _ in stopPreview() }
        .onDisappear { stopPreview() }
        .alert("旁白助手", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func voicePicker(_ label: String, selection: Binding<VoiceEntry?>, choices: [VoiceEntry]) -> some View {
        Picker(label, selection: selection) {
            ForEach(choices, id: \.id) { voice in
                Text("\(voice.name) · \(Locale.current.localizedString(forIdentifier: voice.lang) ?? voice.lang)").tag(Optional(voice))
            }
        }
    }

    private func loadVoices() {
        loading = true
        ExtensionProbe.usableVoices { list in
            DispatchQueue.main.async {
                let voices = (list ?? []).filter { VoiceEntry.isWrappable($0.id) }
                    .sorted { ($0.lang, $0.name, $0.id) < ($1.lang, $1.name, $1.id) }
                mainVoices = voices.filter { LanguageRuns.isChinese($0.lang) }
                secondaryVoices = voices.filter { $0.lang == "en" || $0.lang.hasPrefix("en-") }
                main = mainVoices.first { $0.id == VoiceEntry.tingting.id } ?? mainVoices.first
                secondary = secondaryVoices.first { $0.id == VoiceEntry.samantha.id } ?? secondaryVoices.first
                loading = false
            }
        }
    }

    private func play(_ scheme: VoiceScheme) {
        stopPreview()
        previewing = true
        let text = VoiceOverRate.previewSSML(Self.sample, percent: 50)
        previewTask = Task.detached(priority: .userInitiated) {
            var samples: [Float] = []
            let status = BoostSynthesis.runPieces(ssml: text, scheme: scheme, settings: .shared(), rules: .shared(),
                                                 main: SystemVoice(), other: SystemVoice(), isCancelled: { Task.isCancelled }) {
                samples.append(contentsOf: $0)
            }
            guard !Task.isCancelled else { return }
            let audio = status == .ok && !samples.isEmpty ? WAV.data(samples, sampleRate: SystemVoice.sampleRate) : nil
            await MainActor.run {
                guard !Task.isCancelled else { return }
                previewing = false
                player = audio.flatMap { try? AVAudioPlayer(data: $0) }
                if player?.play() != true { error = "无法试听这组声音，请重新选择后再试。" }
            }
        }
    }

    private func stopPreview() {
        previewTask?.cancel()
        player?.stop()
        previewing = false
    }
}
