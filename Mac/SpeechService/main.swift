import Foundation

/// One session per audio unit. Each request has its own ring, so cancellation also wakes a pending transfer.
private final class SpeechSession: NSObject, SpeechRendering {
    private weak var connection: NSXPCConnection?
    private let worker = SynthWorker(plainText: false)
    private let transfers = DispatchQueue(label: "voassist.mac.pcm")
    private let lock = NSLock()
    private var generation = -1
    private var active: AudioRing?

    init(_ connection: NSXPCConnection) {
        self.connection = connection
        super.init()
        worker.start()
    }

    private func scheme(_ id: UUID) -> VoiceScheme {
        let saved = VoiceScheme.shared().first { $0.id == id } ?? .defaultTingting
        return SchemeAudition.active(for: saved)
    }

    func warm(_ schemeID: UUID) {
        let s = scheme(schemeID)
        worker.warm(s.main, secondary: s.secondary)
    }

    func render(_ ssml: String, schemeID: UUID, generation: Int, finished: @escaping () -> Void) {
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
        let session = SpeechSession(connection)
        connection.exportedInterface = NSXPCInterface(with: SpeechRendering.self)
        connection.exportedObject = session
        connection.remoteObjectInterface = NSXPCInterface(with: SpeechPlayback.self)
        connection.invalidationHandler = { session.stop() }
        connection.resume()
        return true
    }
}

private let delegate = ServiceDelegate()
let listener = NSXPCListener.service()
listener.delegate = delegate
listener.resume()
