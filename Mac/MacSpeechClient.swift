import Foundation
import os

/// XPC delivers PCM off the audio thread. The render block only reads the local ring.
final class MacSpeechClient: NSObject, SpeechPlayback {
    private let ring: AudioRing
    private let connection = NSXPCConnection(serviceName: "com.zdyi.voassist.mac.voice.speech")

    init(ring: AudioRing) {
        self.ring = ring
        super.init()
        connection.exportedInterface = NSXPCInterface(with: SpeechPlayback.self)
        connection.exportedObject = self
        connection.remoteObjectInterface = NSXPCInterface(with: SpeechRendering.self)
        connection.resume()
    }

    func warm(_ schemeID: UUID) {
        (connection.remoteObjectProxy as? SpeechRendering)?.warm(schemeID)
    }

    func submit(_ ssml: String, scheme: VoiceScheme, generation: Int) {
        let finish = { [ring] in ring.finish(gen: generation) }
        let service = connection.remoteObjectProxyWithErrorHandler { error in
            Logger(subsystem: "com.zdyi.voassist", category: "voice").error("Speech service failed: \((error as NSError).code)")
            finish()
        } as? SpeechRendering
        service?.render(ssml, schemeID: scheme.id, generation: generation, finished: finish)
    }

    func cancel(generation: Int) {
        (connection.remoteObjectProxy as? SpeechRendering)?.cancel(generation: generation)
    }

    func stop() { connection.invalidate() }

    func append(_ samples: Data, generation: Int, reply: @escaping (Bool) -> Void) {
        let stride = MemoryLayout<Float>.stride
        guard ring.generation == generation, samples.count.isMultiple(of: stride),
              samples.count <= 2048 * stride else { reply(false); return }
        var pcm = [Float](repeating: 0, count: samples.count / stride)
        _ = pcm.withUnsafeMutableBytes { samples.copyBytes(to: $0) }
        ring.append(pcm, gen: generation)
        _ = ring.waitUntilLow(gen: generation, BoostSynthesis.paceBelow)
        reply(ring.generation == generation)
    }
}
