import Foundation

/// One session per audio unit. Each request has its own ring, so cancellation also wakes a pending transfer.
private final class SpeechSession: NSObject, SpeechRendering {
    private weak var connection: NSXPCConnection?
    private let worker = SynthWorker(plainText: false)
    private let transfers = DispatchQueue(label: "voassist.mac.pcm")
    private let lock = NSLock()
    private var generation = -1
    private var active: AudioRing?
    private let rawWork = DispatchQueue(label: "voassist.mac.raw")
    private let rawVoice = SystemVoice()
    private let managesService: Bool
    private var compatible = false
    private var rawGeneration = -1
    private var rawCancelled = false


    init(_ connection: NSXPCConnection, managesService: Bool) {
        self.connection = connection
        self.managesService = managesService
        super.init()
        worker.start()
    }

    func hello(_ version: Int, reply: @escaping (String?) -> Void) {
        lock.lock(); compatible = version == SpeechServiceIdentity.version; let ok = compatible; lock.unlock()
        reply(ok ? nil : "语音服务版本不匹配，请退出并重新打开完整的旁白助手。")
    }
    private var isCompatible: Bool { lock.lock(); defer { lock.unlock() }; return compatible }
    func catalogue(_ refresh: Bool, reply: @escaping (Data?, String?) -> Void) {
        guard isCompatible else { reply(nil, "请先完成语音服务版本检查。"); return }
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                #if NATIVE_SPEECH_SERVICE
                let catalogue = NativeOrRemoteSpeechBackend.catalogue(refresh: refresh)
                #else
                let catalogue = SpeechCatalogStore.shared.catalogue(refresh: refresh)
                #endif
                reply(try JSONEncoder().encode(catalogue), nil)
            }
            catch { reply(nil, error.localizedDescription) }
        }
    }
    func restart(reply: @escaping () -> Void) {
        guard managesService else { reply(); return }
        ScriptEngine.shared.restart()
        SpeechCatalogStore.shared.invalidate()
        reply()
    }
    func shutdown(reply: @escaping () -> Void) {
        guard managesService else { reply(); return }
        ScriptEngine.shared.restart()
        reply()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { exit(0) }
    }
    func synthesize(_ data: Data, generation: Int, finished: @escaping (String, String?) -> Void) {
        guard isCompatible, data.count <= 1024 * 1024,
              let request = try? JSONDecoder().decode(SpeechBackendRequest.self, from: data),
              request.text != nil || request.ssml != nil,
              request.rate.isFinite, request.pitch.isFinite else { finished("error", "无效的语音请求。"); return }
        lock.lock()
        guard generation > rawGeneration else { lock.unlock(); finished("cancelled", nil); return }
        rawGeneration = generation; rawCancelled = false
        lock.unlock(); rawVoice.wake()
        rawWork.async { [self] in
            func cancelled() -> Bool { lock.lock(); defer { lock.unlock() }; return rawGeneration != generation || rawCancelled }
            guard !cancelled() else { finished("cancelled", nil); return }
            guard let voice = rawVoice.resolve(request.voice) else { finished("error", rawVoice.lastError ?? "所选声音不可用。"); return }
            guard let connection else { finished("cancelled", nil); return }
            let playback = connection.synchronousRemoteObjectProxyWithErrorHandler { _ in } as? SpeechPlayback
            var refused = false, segment = 0
            func take(_ pcm: [Float], _ value: Int) {
                guard !cancelled(), !refused else { return }
                if value != segment { segment = value; playback?.segment(value, generation: generation) }
                for offset in stride(from: 0, to: pcm.count, by: 2048) {
                    guard !cancelled(), !refused else { return }
                    let chunk = Array(pcm[offset..<min(offset + 2048, pcm.count)])
                    var accepted = false
                    playback?.append(chunk.withUnsafeBytes { Data($0) }, generation: generation) { accepted = $0 }
                    refused = !accepted
                }
            }
            let outcome: SystemVoice.Outcome
            if let ssml = request.ssml {
                outcome = rawVoice.speak(ssml: ssml, voice: voice, others: request.otherVoices, stretches: request.otherVoices.count + 1,
                                         isCancelled: { cancelled() || refused }, onPCM: take)
            } else {
                outcome = rawVoice.speak(request.text ?? "", voice: voice, rate: request.rate, pitch: request.pitch,
                                         isCancelled: { cancelled() || refused }) { take($0, 0) }
            }
            finished(String(describing: outcome), rawVoice.lastError)
        }
    }

    private func scheme(_ id: UUID) -> VoiceScheme {
        let saved = VoiceScheme.shared().first { $0.id == id } ?? .defaultTingting
        return SchemeAudition.active(for: saved)
    }

    func warm(_ schemeID: UUID) {
        guard isCompatible else { return }
        let s = scheme(schemeID)
        worker.warm(s.main, secondary: s.secondary)
    }

    func render(_ ssml: String, schemeID: UUID, generation: Int, finished: @escaping () -> Void) {
        guard isCompatible, ssml.utf8.count <= 1024 * 1024 else { finished(); return }
        let ring = AudioRing()
        let gen = ring.reset(producing: true)
        let s = scheme(schemeID)
        lock.lock()
        guard generation > self.generation else { lock.unlock(); finished(); return }
        self.generation = generation
        active?.reset()
        active = ring
        worker.submit(SynthWorker.Job(ssml: ssml, scheme: s, gen: gen, ring: ring))
        lock.unlock()

        transfers.async { [weak self] in
            defer { finished() }
            guard let connection = self?.connection else { ring.reset(); return }
            // A synchronous acknowledgement bounds the PCM queued in XPC when the host stops pulling.
            let playback = connection.synchronousRemoteObjectProxyWithErrorHandler { _ in } as? SpeechPlayback
            while let chunk = ring.takeForTransfer(gen: gen, limit: 2048) {
                var accepted = false
                playback?.append(chunk.withUnsafeBytes { Data($0) }, generation: generation) { accepted = $0 }
                if !accepted { ring.reset(); break }
            }
        }
    }

    func cancel(generation: Int) {
        lock.lock(); defer { lock.unlock() }
        if generation >= rawGeneration { rawGeneration = generation; rawCancelled = true; rawVoice.wake() }
        guard generation >= self.generation else { return }
        self.generation = generation
        active?.reset()
        active = nil
    }

    func stop() {
        cancel(generation: .max)
        worker.stop()
    }
}

private final class ServiceDelegate: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        #if NATIVE_SPEECH_SERVICE
        // 内嵌 XPC 由系统绑定到宿主；沙盒中不能使用按 PID 查询其他进程签名的 API。
        guard connection.effectiveUserIdentifier == getuid() else { return false }
        let manages = false
        #else
        guard let manages = ClientIdentity.authorize(connection) else { return false }
        #endif
        let session = SpeechSession(connection, managesService: manages)
        connection.exportedInterface = NSXPCInterface(with: SpeechRendering.self)
        connection.exportedObject = session
        connection.remoteObjectInterface = NSXPCInterface(with: SpeechPlayback.self)
        connection.invalidationHandler = { session.stop() }
        connection.resume()
        return true
    }
}

#if NATIVE_SPEECH_SERVICE
SystemVoice.configureBackend { NativeOrRemoteSpeechBackend() }
#else
SystemVoice.configureBackend { HybridSpeechBackend() }
#endif
signal(SIGPIPE, SIG_IGN)
private let delegate = ServiceDelegate()
#if NATIVE_SPEECH_SERVICE
let listener = NSXPCListener.service()
#else
let listener = NSXPCListener(machServiceName: SpeechServiceIdentity.name)
#endif
listener.delegate = delegate
listener.resume()

RunLoop.main.run()
