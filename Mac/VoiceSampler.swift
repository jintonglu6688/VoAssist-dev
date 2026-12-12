import AVFoundation
import SwiftUI

@MainActor final class MacVoiceSampler: ObservableObject {
    private var task: Task<Void, Never>?
    private var player: AVAudioPlayer?
    private var generation = 0
    func stop() { generation += 1; task?.cancel(); task = nil; player?.stop(); player = nil }
    func play(_ entry: VoiceEntry, text: String, onError: @escaping (String) -> Void) {
        stop(); let token = generation
        task = Task.detached(priority: .userInitiated) { [weak self] in
            let voice = SystemVoice()
            var pcm: [Float] = []
            var status = SystemVoice.Outcome.rejected
            if let resolved = voice.resolve(entry) {
                status = voice.speak(text, voice: resolved, rate: 0.5, pitch: 1, isCancelled: { Task.isCancelled }) { pcm.append(contentsOf: $0) }
            }
            guard !Task.isCancelled else { return }
            let audio = status == .done && !pcm.isEmpty ? WAV.data(pcm, sampleRate: SystemVoice.sampleRate) : nil
            let error = voice.lastError ?? L10n.text("所选声音没有返回音频，请刷新声音后重试。")
            await MainActor.run {
                guard let self, self.generation == token else { return }
                do {
                    guard let audio else { onError(error); return }
                    self.player = try AVAudioPlayer(data: audio)
                    if self.player?.play() != true { onError(L10n.text("无法播放试听音频。")) }
                } catch { onError(error.localizedDescription) }
            }
        }
    }
}
