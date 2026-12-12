import AVFoundation
import SwiftUI

/// Audition unsaved settings without publishing a voice or writing shared files.
struct DraftPreview: View {
    static let sample = VoiceSamples.mixed

    let scheme: VoiceScheme
    var rules: [ReadingRule]?
    var showsRate = false
    var testSingleRule = false
    @AppStorage("previewVOPercent") private var percent = 50.0
    @State var text = Self.sample
    @State private var synthesizing = false
    @State private var task: Task<Void, Never>?
    @State private var player: AVAudioPlayer?
    @State private var failed = false
    @State private var failureMessage = ""

    var body: some View {
        TextField(L10n.text("试听文字"), text: $text)
        if let rules, !text.isEmpty {
            let pieces = BoostSynthesis.pieces(text, scheme: scheme, rules: RuleBook(rules))
            let result = testSingleRule ? RuleBook(rules).apply(text) : pieces.map { piece in
                let voice = scheme.entry(for: piece.voice) ?? scheme.main
                return "【\(voice.name)】\(piece.text)"
            }.joined()
            LabeledContent(L10n.text("朗读结果"), value: result.isEmpty ? L10n.text("（没有可读的内容）") : result)
                .lineLimit(3).textSelection(.enabled)
        }
        if showsRate {
            Slider(value: $percent, in: 0...100, step: 5) { Text(L10n.text("试听时的旁白语速")) }
                .accessibilityValue(Text("\(Int(percent))%"))
            Text("\(Int(percent))%").monospacedDigit().accessibilityHidden(true)
        }
        Button(synthesizing ? L10n.text("正在合成…") : L10n.text("试听例句"), action: play)
            .disabled(synthesizing || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .onChange(of: scheme) { _ in stop() }
            .onChange(of: rules) { _ in stop() }
            .onChange(of: percent) { _ in stop() }
            .onChange(of: text) { _ in stop() }
            .onDisappear(perform: stop)
            .alert(L10n.text("无法试听这段文字"), isPresented: $failed) { Button(L10n.text("好")) {} } message: { Text(failureMessage) }
    }

    private func play() {
        stop()
        synthesizing = true
        let ssml = VoiceOverRate.previewSSML(text, percent: showsRate ? percent : 50)
        task = Task.detached(priority: .userInitiated) { [scheme, rules] in
            var samples: [Float] = []
            let book = rules.map(RuleBook.init) ?? .shared()
            let main = SystemVoice(), other = SystemVoice(), third = SystemVoice()
            let status = BoostSynthesis.runPieces(ssml: ssml, scheme: scheme, settings: .shared(), rules: book,
                                                 main: main, other: other, third: third, isCancelled: { Task.isCancelled }) {
                samples.append(contentsOf: $0)
            }
            guard !Task.isCancelled else { return }
            let audio = status == .ok && !samples.isEmpty ? WAV.data(samples, sampleRate: SystemVoice.sampleRate) : nil
            await MainActor.run {
                guard !Task.isCancelled else { return }
                synthesizing = false
                player = audio.flatMap { try? AVAudioPlayer(data: $0) }
                failureMessage = main.lastError ?? other.lastError ?? third.lastError ?? L10n.text("没有收到音频，请检查后台语音服务。")
                failed = player?.play() != true
            }
        }
    }

    private func stop() {
        task?.cancel()
        player?.stop()
        synthesizing = false
    }
}
