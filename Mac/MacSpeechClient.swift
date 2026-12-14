import Foundation
import os

/// 扩展只接收音频。连接可以重建，但旧代次的朗读不会自动重放。
final class MacSpeechClient: NSObject, SpeechPlayback {
    private let ring: AudioRing
    private let lock = NSLock()
    private let connection = SpeechConnection()
    private var voices: [VoiceEntry] = []
    private var fetching = false

    init(ring: AudioRing) { self.ring = ring; super.init() }
    private func service(generation: Int? = nil) -> SpeechRendering {
        let active = connection.acquire {
            let c = NSXPCConnection(serviceName: SpeechServiceIdentity.nativeName)
            c.exportedInterface = NSXPCInterface(with: SpeechPlayback.self)
            c.exportedObject = PlaybackReceiver(self)
            c.remoteObjectInterface = NSXPCInterface(with: SpeechRendering.self)
            return c
        }
        return active.remoteObjectProxyWithErrorHandler { [ring] error in
            DiagnosticLog.write("语音服务连接失败：\(error.localizedDescription)")
            if let generation { ring.finish(gen: generation) }
        } as! SpeechRendering
    }
    func warm(_ schemeID: UUID) {
        let proxy = service()
        proxy.hello(SpeechServiceIdentity.version) { error in if error == nil { proxy.warm(schemeID) } }
    }
    func submit(_ ssml: String, scheme: VoiceScheme, generation: Int) {
        let proxy = service(generation: generation)
        proxy.hello(SpeechServiceIdentity.version) { [ring] error in
            guard error == nil, ring.generation == generation else { ring.finish(gen: generation); return }
            proxy.render(ssml, schemeID: scheme.id, generation: generation) { ring.finish(gen: generation) }
        }
    }
    func cancel(generation: Int) { service().cancel(generation: generation) }
    func stop() { connection.invalidate() }
    func availableVoices() -> [VoiceEntry] {
        lock.lock(); let result = voices; let start = !fetching && voices.isEmpty; if start { fetching = true }; lock.unlock()
        if start {
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let catalogue = NativeOrRemoteSpeechBackend.catalogue()
                guard let self else { return }
                lock.lock(); voices = catalogue.voices; fetching = false; lock.unlock()
            }
        }
        return result
    }
    func append(_ samples: Data, generation: Int, reply: @escaping (Bool) -> Void) {
        guard ring.generation == generation, samples.count.isMultiple(of: 4), samples.count <= 2048 * 4 else { reply(false); return }
        var pcm = [Float](repeating: 0, count: samples.count / 4)
        _ = pcm.withUnsafeMutableBytes { samples.copyBytes(to: $0) }
        guard pcm.allSatisfy(\.isFinite) else { reply(false); return }
        ring.append(pcm, gen: generation)
        _ = ring.waitUntilLow(gen: generation, BoostSynthesis.paceBelow)
        reply(ring.generation == generation)
    }
    func segment(_ value: Int, generation: Int) {} // 方案已在服务中完成分段和 Sonic 处理。
}
