import AVFoundation
import Foundation

/// 普通声音在当前合成进程直接使用；只有无法原生创建的声音需要独立服务。
final class NativeOrRemoteSpeechBackend: SpeechBackend {
    private let remote = RemoteSpeechBackend()
    func resolve(_ entry: VoiceEntry) throws -> ResolvedSpeechVoice {
        guard VoiceEntry.isWrappable(entry.id) else { throw SpeechBackendError("不能使用语音扩展作为底层声音。") }
        if AVSpeechSynthesisVoice.speechVoices().contains(where: { $0.identifier == entry.id }),
           let native = AVSpeechSynthesisVoice(identifier: entry.id), native.identifier == entry.id {
            return ResolvedSpeechVoice(entry: entry, native: native)
        }
        return try remote.resolve(entry)
    }
    func wake() { remote.wake() }
    func speak(_ request: SpeechBackendRequest, isCancelled: () -> Bool,
               onPCM: ([Float], Int) -> Void) throws -> SystemVoice.Outcome {
        try remote.speak(request, isCancelled: isCancelled, onPCM: onPCM)
    }
    /// 列表读取失败时仍保留本进程可用的系统声音。
    static func catalogue(refresh: Bool = false) -> SpeechCatalog {
        let native = AVSpeechSynthesisVoice.speechVoices().map { VoiceEntry(id: $0.identifier, name: $0.name, lang: $0.language) }
        do {
            let remote = try RemoteSpeechBackend.catalogue(refresh: refresh)
            return SpeechCatalog.select(native: native, script: remote.voices, warning: remote.warning)
        } catch {
            return SpeechCatalog.select(native: native, script: [], warning: error.localizedDescription)
        }
    }
}
