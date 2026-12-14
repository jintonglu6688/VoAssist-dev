import AVFoundation
import AudioToolbox
import Foundation

/// 独立测试扩展，仅用于验证进程外加载与 PCM 通道；不替换正式助手扩展。
final class ProbeAudioUnit: AVSpeechSynthesisProviderAudioUnit, ProbeEvents {
    private let connection = NSXPCConnection(machServiceName: probeServiceName)
    private let lock = NSLock()
    private var voices: [[String: String]] = []
    private var nativeIDs: [String] = []
    private var chosen = ""
    private var request = ""
    private var samples: [Float] = []
    private var head = 0
    private var ended = false
    private var failure = ""
    private var bus: AUAudioUnitBus
    private var buses: AUAudioUnitBusArray!
    private var service: ProbeService {
        connection.remoteObjectProxyWithErrorHandler { [weak self] error in
            guard let self else { return }
            self.lock.lock(); self.failure = error.localizedDescription; self.ended = true; self.lock.unlock()
        } as! ProbeService
    }
    override init(componentDescription: AudioComponentDescription, options: AudioComponentInstantiationOptions = []) throws {
        bus = try AUAudioUnitBus(format: AVAudioFormat(standardFormatWithSampleRate: 22050, channels: 1)!)
        try super.init(componentDescription: componentDescription, options: options)
        buses = AUAudioUnitBusArray(audioUnit: self, busType: .output, busses: [bus])
        connection.remoteObjectInterface = NSXPCInterface(with: ProbeService.self)
        connection.exportedInterface = NSXPCInterface(with: ProbeEvents.self)
        connection.exportedObject = self
        connection.resume()
        service.report { [weak self] data in
            guard let self, let report = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            self.lock.lock(); self.nativeIDs = (report["native"] as? [[String: String]] ?? []).compactMap { $0["id"] }; self.lock.unlock()
            self.send(["id": "catalogue", "op": "list"])
        }
    }
    private func send(_ command: [String: Any]) { service.send(try! JSONSerialization.data(withJSONObject: command)) }
    override var outputBusses: AUAudioUnitBusArray { buses }
    override var speechVoices: [AVSpeechSynthesisProviderVoice] {
        get { [AVSpeechSynthesisProviderVoice(name: "VoAssist 临时链路测试", identifier: "com.yxycode17.voassist.probevoice", primaryLanguages: ["zh-CN"], supportedLanguages: ["zh-CN", "en-US", "ja-JP"])] }
        set {}
    }
    override var fullState: [String: Any]? {
        get { lock.lock(); defer { lock.unlock() }; return ["pid": getpid(), "voices": voices, "nativeIDs": nativeIDs, "error": failure, "request": request, "buffered": samples.count - head, "ended": ended, "chosen": chosen] }
        set { lock.lock(); chosen = newValue?["voice"] as? String ?? chosen; lock.unlock() }
    }
    override func synthesizeSpeechRequest(_ speechRequest: AVSpeechSynthesisProviderRequest) {
        cancelSpeechRequest()
        lock.lock()
        request = UUID().uuidString; let id = request, voice = chosen
        samples = []; head = 0; ended = false; failure = ""
        lock.unlock()
        send(["id": id, "op": "speak", "instance": "appex", "voice": voice, "ssml": speechRequest.ssmlRepresentation])
    }
    override func cancelSpeechRequest() {
        lock.lock(); let old = request; request = ""; samples = []; head = 0; ended = true; lock.unlock()
        if !old.isEmpty { send(["id": old, "op": "cancel"]) }
    }
    func event(_ metadata: Data, pcm: Data) {
        guard let meta = try? JSONSerialization.jsonObject(with: metadata) as? [String: Any] else { return }
        lock.lock(); defer { lock.unlock() }
        if meta["type"] as? String == "voices" { voices = meta["voices"] as? [[String: String]] ?? []; return }
        guard meta["id"] as? String == request else { return }
        switch meta["type"] as? String {
        case "pcm":
            guard pcm.count.isMultiple(of: 4), samples.count - head < 2_000_000 else { failure = "PCM 缓冲异常"; ended = true; return }
            var chunk = [Float](repeating: 0, count: pcm.count / 4)
            _ = chunk.withUnsafeMutableBytes { pcm.copyBytes(to: $0) }
            samples.append(contentsOf: chunk)
        case "done", "cancelled": ended = true
        case "error": failure = meta["error"] as? String ?? "脚本失败"; ended = true
        default: break
        }
    }
    override var internalRenderBlock: AUInternalRenderBlock {
        return { [weak self] flags, _, count, _, data, _, _ in
            guard let self else { return noErr }
            let buffers = UnsafeMutableAudioBufferListPointer(data)
            self.lock.lock(); defer { self.lock.unlock() }
            let n = min(Int(count), self.samples.count - self.head)
            guard let target = buffers[0].mData?.assumingMemoryBound(to: Float.self) else { return kAudio_ParamError }
            for i in 0..<n { target[i] = self.samples[self.head + i] }
            if n < Int(count) { (target + n).update(repeating: 0, count: Int(count) - n) }
            self.head += n
            if self.ended && self.head == self.samples.count {
                flags.pointee.insert(.offlineUnitRenderAction_Complete)
                buffers[0].mDataByteSize = UInt32(n * 4)
            } else { buffers[0].mDataByteSize = count * 4 }
            return noErr
        }
    }
}

@objc(ProbeFactory)
final class ProbeFactory: NSObject, AUAudioUnitFactory {
    func createAudioUnit(with componentDescription: AudioComponentDescription) throws -> AUAudioUnit { try ProbeAudioUnit(componentDescription: componentDescription) }
    func beginRequest(with context: NSExtensionContext) {}
}
