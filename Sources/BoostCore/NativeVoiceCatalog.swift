#if os(macOS)
import AVFoundation
import Foundation

/// 同一进程的合成器共用原生目录，避免在每句及每轮预热中重复查询系统。
final class NativeVoiceCatalog {
    static let shared = NativeVoiceCatalog(observesChanges: true)
    private let lock = NSLock()
    private let load: () -> [VoiceEntry]
    private var cached: [VoiceEntry]?
    private var loadedAt = Date.distantPast
    private var observer: NSObjectProtocol?

    init(observesChanges: Bool = false, load: @escaping () -> [VoiceEntry] = {
        AVSpeechSynthesisVoice.speechVoices().map { VoiceEntry(id: $0.identifier, name: $0.name, lang: $0.language) }
    }) {
        self.load = load
        if observesChanges, #available(macOS 14, *) {
            observer = NotificationCenter.default.addObserver(forName: AVSpeechSynthesizer.availableVoicesDidChangeNotification,
                                                               object: nil, queue: nil) { [weak self] _ in
                // 系统可能在枚举过程中通知变化；异步失效避免重入目录锁。
                DispatchQueue.global(qos: .utility).async { [weak self] in self?.invalidate() }
            }
        }
    }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    func entries(refresh: Bool = false) -> [VoiceEntry] {
        lock.lock(); defer { lock.unlock() }
        // macOS 13 没有声音变化通知，定期重新加载；新系统按通知或显式刷新失效。
        var expired = false
        if #unavailable(macOS 14) { expired = Date().timeIntervalSince(loadedAt) >= 60 }
        if cached == nil || refresh || expired { cached = load(); loadedAt = Date() }
        return cached ?? []
    }
    func invalidate() { lock.lock(); cached = nil; lock.unlock() }
}
#endif
