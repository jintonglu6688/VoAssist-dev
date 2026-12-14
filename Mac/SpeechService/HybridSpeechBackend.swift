import AVFoundation
import Foundation

final class SpeechCatalogStore {
    static let shared = SpeechCatalogStore()
    private let lock = NSLock()
    private let nativeLock = NSLock()
    private var cached: SpeechCatalog?
    private var loaded = Date.distantPast
    private var nativeCache: [AVSpeechSynthesisVoice]?

    func native(refresh: Bool = false) -> [AVSpeechSynthesisVoice] {
        nativeLock.lock(); defer { nativeLock.unlock() }
        if nativeCache == nil || refresh { nativeCache = AVSpeechSynthesisVoice.speechVoices() }
        return nativeCache ?? []
    }
    func catalogue(refresh: Bool = false) -> SpeechCatalog {
        lock.lock(); defer { lock.unlock() }
        if !refresh, let cached, Date().timeIntervalSince(loaded) < (cached.warning == nil ? 60 : 5) { return cached }
        let local = native(refresh: refresh).map { VoiceEntry(id: $0.identifier, name: $0.name, lang: $0.language) }
        let (id, inbox) = ScriptEngine.shared.begin(["op": "list", "refresh": refresh])
        defer { ScriptEngine.shared.finish(id) }
        let deadline = Date().addingTimeInterval(30)
        var script: [VoiceEntry] = [], warning: String?
        while Date() < deadline {
            guard let event = inbox.next() else { continue }
            if let error = event.error { warning = error; break }
            if let data = event.metadata,
               let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let voices = object["voices"] as? [[String: String]] {
                script = voices.compactMap { row in
                    guard let id = row["id"], let name = row["name"], let lang = row["lang"] else { return nil }
                    return VoiceEntry(id: id, name: name, lang: lang)
                }
                break
            }
        }
        if script.isEmpty && warning == nil { warning = L10n.text("读取扩展声音超时。请确认已安装 Xcode Command Line Tools，然后刷新声音。") }
        let result = SpeechCatalog.select(native: local, script: script, warning: warning)
        cached = result; loaded = Date()
        return result
    }
    func invalidate() { lock.lock(); cached = nil; lock.unlock(); nativeLock.lock(); nativeCache = nil; nativeLock.unlock() }
}

final class HybridSpeechBackend: SpeechBackend {
    private let instance = UUID().uuidString
    private let lock = NSLock()
    private var inbox: SpeechInbox?
    deinit { ScriptEngine.shared.release(instance) }

    func resolve(_ entry: VoiceEntry) throws -> ResolvedSpeechVoice {
        guard VoiceEntry.isWrappable(entry.id) else { throw SpeechBackendError(L10n.text("不能将助手自身或其他语音扩展用作底层声音。")) }
        if let voice = SpeechCatalogStore.shared.native().first(where: { $0.identifier == entry.id }) {
            guard let created = AVSpeechSynthesisVoice(identifier: entry.id), created.identifier == entry.id else {
                throw SpeechBackendError(L10n.text("无法创建“\(entry.name)”，请刷新声音后重新选择。"))
            }
            return ResolvedSpeechVoice(entry: VoiceEntry(id: voice.identifier, name: voice.name, lang: voice.language), native: created)
        }
        let catalogue = SpeechCatalogStore.shared.catalogue()
        guard catalogue.scriptIDs.contains(entry.id), let voice = catalogue.voices.first(where: { $0.id == entry.id }) else {
            throw SpeechBackendError(catalogue.warning ?? L10n.text("“\(entry.name)”已不可用，请刷新声音后重新选择。"))
        }
        return ResolvedSpeechVoice(entry: voice)
    }
    func wake() { lock.lock(); let current = inbox; lock.unlock(); current?.wake() }
    func speak(_ request: SpeechBackendRequest, isCancelled: () -> Bool,
               onPCM: ([Float], Int) -> Void) throws -> SystemVoice.Outcome {
        if isCancelled() { return .cancelled }
        var command: [String: Any] = ["op": "speak", "instance": instance, "voice": request.voice.id,
                                       "rate": request.rate, "pitch": request.pitch, "others": request.otherVoices]
        if let text = request.text { command["text"] = text }
        if let ssml = request.ssml { command["ssml"] = ssml }
        let (id, current) = ScriptEngine.shared.begin(command)
        lock.lock(); inbox = current; lock.unlock()
        defer {
            ScriptEngine.shared.finish(id)
            lock.lock(); inbox = nil; lock.unlock()
        }
        var lastEvent = Date()
        while true {
            if isCancelled() { ScriptEngine.shared.cancel(id); return .cancelled }
            if let event = current.next() {
                lastEvent = Date()
                if let error = event.error { ScriptEngine.shared.cancel(id); throw SpeechBackendError(error) }
                if !event.samples.isEmpty || event.segment > 0 { onPCM(event.samples, event.segment) }
                switch event.terminal {
                case "done": return .done
                case "cancelled": return .cancelled
                default: break
                }
            }
            if Date().timeIntervalSince(lastEvent) > request.timeout {
                ScriptEngine.shared.cancel(id)
                throw SpeechBackendError(L10n.text("所选声音未及时返回音频。请重新朗读或重启语音服务。"))
            }
        }
    }
}
