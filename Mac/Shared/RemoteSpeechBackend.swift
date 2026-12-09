import Foundation

/// 沙盒 App 的逻辑合成器。目录和音频均来自独立服务，前端不创建脚本声音对象。
final class RemoteSpeechBackend: NSObject, SpeechBackend, SpeechPlayback {
    private let lock = NSLock()
    private var connection: NSXPCConnection?
    private var inbox: SpeechInbox?
    private var generation = 0
    private var currentSegment = 0

    private func service() -> SpeechRendering {
        lock.lock(); defer { lock.unlock() }
        if connection == nil {
            let c = NSXPCConnection(machServiceName: SpeechServiceIdentity.name)
            c.remoteObjectInterface = NSXPCInterface(with: SpeechRendering.self)
            c.exportedInterface = NSXPCInterface(with: SpeechPlayback.self)
            c.exportedObject = PlaybackReceiver(self)
            c.interruptionHandler = { [weak self] in self?.disconnected(L10n.text("语音服务已中断，请重新朗读。")) }
            c.invalidationHandler = { [weak self] in self?.disconnected(L10n.text("语音服务不可用，请在“后台服务”中检查状态。")) }
            c.resume(); connection = c
        }
        return connection!.remoteObjectProxyWithErrorHandler { [weak self] error in
            self?.disconnected(L10n.text("无法连接语音服务：\(error.localizedDescription)"))
        } as! SpeechRendering
    }
    private func disconnected(_ message: String) {
        lock.lock(); let current = inbox; let old = connection; connection = nil; lock.unlock()
        old?.invalidationHandler = nil; old?.interruptionHandler = nil; old?.invalidate()
        current?.push(.init(terminal: "error", error: message))
    }
    deinit { connection?.invalidate() }

    /// 只在后台线程调用。接口保留显式刷新，脚本错误作为 warning 返回。
    static func catalogue(refresh: Bool = false) throws -> SpeechCatalog {
        let client = RemoteSpeechBackend(), response = SpeechInbox()
        client.lock.lock(); client.inbox = response; client.lock.unlock()
        client.service().hello(SpeechServiceIdentity.version) { error in
            if let error { response.push(.init(terminal: "error", error: error)); return }
            client.service().catalogue(refresh) { data, error in
                response.push(.init(terminal: error == nil ? "done" : "error", error: error, metadata: data))
            }
        }
        let deadline = Date().addingTimeInterval(35)
        while Date() < deadline {
            if let event = response.next() {
                if let error = event.error { throw SpeechBackendError(error) }
                if let data = event.metadata { return try JSONDecoder().decode(SpeechCatalog.self, from: data) }
            }
        }
        throw SpeechBackendError(L10n.text("读取声音列表超时，请检查后台服务状态。"))
    }
    func resolve(_ entry: VoiceEntry) throws -> ResolvedSpeechVoice {
        guard VoiceEntry.isWrappable(entry.id) else { throw SpeechBackendError(L10n.text("不能使用语音扩展作为底层声音。")) }
        // 服务端在每次合成时精确解析；此处无需在沙盒中创建 AVSpeechSynthesisVoice。
        return ResolvedSpeechVoice(entry: entry)
    }
    func wake() { lock.lock(); let current = inbox; lock.unlock(); current?.wake() }
    func speak(_ request: SpeechBackendRequest, isCancelled: () -> Bool,
               onPCM: ([Float], Int) -> Void) throws -> SystemVoice.Outcome {
        if isCancelled() { return .cancelled }
        let current = SpeechInbox()
        lock.lock(); generation += 1; let token = generation; currentSegment = 0; inbox = current; lock.unlock()
        let proxy = service()
        defer { lock.lock(); if generation == token { inbox = nil }; lock.unlock(); current.abandon() }
        let data = try JSONEncoder().encode(request)
        proxy.hello(SpeechServiceIdentity.version) { error in
            if let error { current.push(.init(terminal: "error", error: error)); return }
            proxy.synthesize(data, generation: token) { status, error in current.push(.init(terminal: status, error: error)) }
        }
        var news = Date()
        while true {
            if isCancelled() { proxy.cancel(generation: token); return .cancelled }
            if let event = current.next() {
                news = Date()
                if let error = event.error { proxy.cancel(generation: token); throw SpeechBackendError(error) }
                if !event.samples.isEmpty || event.segment > 0 { onPCM(event.samples, event.segment) }
                switch event.terminal {
                case "done": return .done
                case "cancelled": return .cancelled
                case "rejected": return .rejected
                case "timedOut": throw SpeechBackendError(L10n.text("声音合成超时。"))
                default: break
                }
            }
            if Date().timeIntervalSince(news) > max(request.timeout, 35) {
                proxy.cancel(generation: token); throw SpeechBackendError(L10n.text("语音服务响应超时。"))
            }
        }
    }
    func append(_ samples: Data, generation: Int, reply: @escaping (Bool) -> Void) {
        lock.lock(); let current = generation == self.generation ? inbox : nil; let segment = currentSegment; lock.unlock()
        guard let current, samples.count <= 2048 * 4, samples.count.isMultiple(of: 4) else { reply(false); return }
        var pcm = [Float](repeating: 0, count: samples.count / 4)
        _ = pcm.withUnsafeMutableBytes { samples.copyBytes(to: $0) }
        guard pcm.allSatisfy(\.isFinite) else { reply(false); return }
        reply(current.push(.init(samples: pcm, segment: segment)))
    }
    func segment(_ value: Int, generation: Int) {
        lock.lock(); defer { lock.unlock() }
        guard generation == self.generation else { return }
        currentSegment = value; inbox?.push(.init(segment: value))
    }
}

/// NSXPCConnection 强持有 exportedObject；弱转发避免客户端无法释放。
final class PlaybackReceiver: NSObject, SpeechPlayback {
    weak var receiver: SpeechPlayback?
    init(_ receiver: SpeechPlayback) { self.receiver = receiver }
    func append(_ samples: Data, generation: Int, reply: @escaping (Bool) -> Void) {
        guard let receiver else { reply(false); return }; receiver.append(samples, generation: generation, reply: reply)
    }
    func segment(_ value: Int, generation: Int) { receiver?.segment(value, generation: generation) }
}
