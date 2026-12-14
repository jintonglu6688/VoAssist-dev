import AVFoundation
import Foundation

/// 上层只持有声音描述，脚本声音不需要在调用进程创建 AVSpeechSynthesisVoice。
public struct ResolvedSpeechVoice {
    public let entry: VoiceEntry
    let native: AVSpeechSynthesisVoice?
    public var identifier: String { entry.id }
    public var language: String { entry.lang }

    public init(entry: VoiceEntry, native: AVSpeechSynthesisVoice? = nil) {
        self.entry = entry
        self.native = native
    }
}

public struct SpeechBackendRequest: Codable {
    public var voice: VoiceEntry
    public var text: String?
    public var ssml: String?
    public var rate: Float = 0.5
    public var pitch: Float = 1
    public var otherVoices: [String] = []
    public var timeout: TimeInterval = 15

    public init(voice: VoiceEntry, text: String? = nil, ssml: String? = nil,
                rate: Float = 0.5, pitch: Float = 1, otherVoices: [String] = [], timeout: TimeInterval = 15) {
        self.voice = voice; self.text = text; self.ssml = ssml
        self.rate = rate; self.pitch = pitch; self.otherVoices = otherVoices; self.timeout = timeout
    }
}

/// 每个 SystemVoice 对应一个逻辑实例；实现方可以共享进程和声音目录。
public protocol SpeechBackend: AnyObject {
    func resolve(_ entry: VoiceEntry) throws -> ResolvedSpeechVoice
    func speak(_ request: SpeechBackendRequest, isCancelled: () -> Bool,
               onPCM: ([Float], Int) -> Void) throws -> SystemVoice.Outcome
    func wake()
}

public struct SpeechBackendError: LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}
