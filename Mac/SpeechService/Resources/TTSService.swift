// 此文件作为资源由 /usr/bin/swift 执行，不能加入 Swift 编译源文件。
import AVFoundation
import Foundation

// stdout：UInt32 大端 JSON 长度 + JSON + JSON 声明的二进制 Float32 PCM。
// stdin：逐行 JSON。输出队列与主线程分离，管道拥塞不阻塞取消操作。
final class Output {
    let queue = DispatchQueue(label: "voassist.script.output")
    private let lock = NSLock()
    private var pending = 0
    func send(_ metadata: [String: Any], pcm: Data = Data()) {
        var meta = metadata; meta["bytes"] = pcm.count
        guard let json = try? JSONSerialization.data(withJSONObject: meta) else { return }
        var size = UInt32(json.count).bigEndian
        var data = withUnsafeBytes(of: &size) { Data($0) }; data.append(json); data.append(pcm)
        lock.lock(); pending += data.count; let overflow = pending > 16 * 1024 * 1024; lock.unlock()
        // 有限缓冲；异常退出由父进程统一报告，不能静默丢音频。
        if overflow { exit(74) }
        queue.async {
            do { try FileHandle.standardOutput.write(contentsOf: data) } catch { exit(74) }
            self.lock.lock(); self.pending -= data.count; self.lock.unlock()
        }
    }
}
let output = Output()

final class Adapter {
    let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 22050, channels: 1, interleaved: false)!
    var converter: AVAudioConverter?
    var source: AVAudioFormat?
    func convert(_ buffer: AVAudioPCMBuffer?, end: Bool = false) throws -> [Float] {
        if let buffer, source != buffer.format {
            source = buffer.format
            converter = AVAudioConverter(from: buffer.format, to: target)
        }
        guard let converter else { throw NSError(domain: "PCM", code: 1) }
        let capacity = AVAudioFrameCount(Double(buffer?.frameLength ?? 0) * target.sampleRate / source!.sampleRate) + 4096
        let result = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity)!
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: result, error: &error) { _, state in
            if let buffer, !supplied { supplied = true; state.pointee = .haveData; return buffer }
            state.pointee = end ? .endOfStream : .noDataNow
            return nil
        }
        if let error { throw error }
        if status == .error { throw NSError(domain: "PCM", code: 2) }
        return Array(UnsafeBufferPointer(start: result.floatChannelData![0], count: Int(result.frameLength)))
    }
}

final class Instance: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    let synth = AVSpeechSynthesizer()
    var request: String?
    var utterance: AVSpeechUtterance?
    var adapter = Adapter()
    var segment = 0
    var hadAudio = false
    var retired = false
    override init() { super.init(); synth.delegate = self }
    func finish(_ status: String, error: String? = nil) {
        guard let id = request else { return }
        request = nil
        var meta: [String: Any] = ["id": id, "type": status]
        if let error { meta["error"] = error }
        output.send(meta)
    }
    func stop() { retired = true; finish("cancelled"); synth.stopSpeaking(at: .immediate) }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        guard u === utterance else { return }
        finish(hadAudio ? "done" : "error", error: hadAudio ? nil : "所选声音没有返回音频，请重新选择声音。")
    }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) {
        guard u === utterance else { return }; finish("cancelled")
    }
    func start(_ command: [String: Any], id: String, voice: AVSpeechSynthesisVoice) {
        let phrase: AVSpeechUtterance
        if let ssml = command["ssml"] as? String {
            guard let u = AVSpeechUtterance(ssmlRepresentation: ssml) else {
                output.send(["id": id, "type": "error", "error": "无效的 SSML"]); return
            }
            phrase = u
        } else {
            phrase = AVSpeechUtterance(string: command["text"] as? String ?? "")
            phrase.rate = min(max(command["rate"] as? Float ?? 0.5, 0), 1)
            phrase.pitchMultiplier = min(max(command["pitch"] as? Float ?? 1, 0.5), 2)
        }
        phrase.voice = voice
        phrase.volume = min(max(command["volume"] as? Float ?? 1, 0), 1)
        request = id; utterance = phrase; adapter = Adapter(); segment = 0; hadAudio = false
        synth.write(phrase) { [weak self] buffer in
            // 不依赖回调线程；AVFoundation 对象与请求状态均由主队列管理。
            guard let self, let pcm = buffer as? AVAudioPCMBuffer else { return }
            if Thread.isMainThread { self.consume(pcm, id: id) }
            else { DispatchQueue.main.async { self.consume(pcm, id: id) } }
        }
    }
    func consume(_ pcm: AVAudioPCMBuffer, id: String) {
        guard request == id else { return }
        do {
            let samples: [Float]
            if pcm.frameLength == 0 {
                samples = adapter.converter == nil ? [] : try adapter.convert(nil, end: true)
            } else { samples = try adapter.convert(pcm) }
            if !samples.isEmpty {
                hadAudio = true
                output.send(["id": id, "type": "pcm", "segment": segment, "sampleRate": 22050],
                            pcm: samples.withUnsafeBytes { Data($0) })
            }
            if pcm.frameLength == 0 {
                segment += 1; adapter = Adapter()
                output.send(["id": id, "type": "segment", "segment": segment])
            }
        } catch { finish("error", error: "PCM 转换失败：\(error.localizedDescription)"); synth.stopSpeaking(at: .immediate) }
    }
}

var instances: [String: Instance] = [:]
var voices: [String: AVSpeechSynthesisVoice] = [:]
func refresh() { voices = Dictionary(AVSpeechSynthesisVoice.speechVoices().map { ($0.identifier, $0) }, uniquingKeysWith: { a, _ in a }) }
func handle(_ command: [String: Any]) {
    guard let id = command["id"] as? String, let op = command["op"] as? String else { return }
    switch op {
    case "list":
        if voices.isEmpty || command["refresh"] as? Bool == true { refresh() }
        let list = voices.values.map { ["id": $0.identifier, "name": $0.name, "lang": $0.language,
                                        "quality": String($0.quality.rawValue), "gender": String($0.gender.rawValue)] }
        output.send(["id": id, "type": "voices", "voices": list])
    case "cancel":
        for instance in instances.values where instance.request == id { instance.stop() }
    case "shutdown":
        for instance in instances.values { instance.stop() }; exit(0)
    case "release":
        if let key = command["instance"] as? String { instances.removeValue(forKey: key)?.stop() }
    case "speak":
        guard let key = command["instance"] as? String, let voiceID = command["voice"] as? String else { return }
        // identifier 只作精确匹配；不根据名称、前缀或质量挑选替代声音。
        for other in command["others"] as? [String] ?? [] {
            guard AVSpeechSynthesisVoice(identifier: other)?.identifier == other else {
                output.send(["id": id, "type": "error", "error": "副声音已不可用，请重新选择。"]); return
            }
        }
        guard let voice = AVSpeechSynthesisVoice(identifier: voiceID), voice.identifier == voiceID else {
            output.send(["id": id, "type": "error", "error": "所选声音已不可用，请刷新列表并重新选择。"]); return
        }
        if let old = instances[key], old.request != nil { old.stop() }
        // 取消后的合成器可能尚在退出；保留空闲实例，忙碌时换新实例。
        let instance: Instance
        if let old = instances[key], !old.retired, !old.synth.isSpeaking { instance = old } else { instance = Instance() }
        instances[key] = instance; instance.start(command, id: id, voice: voice)
    default: output.send(["id": id, "type": "error", "error": "未知语音操作"])
    }
}
signal(SIGPIPE, SIG_IGN)
DispatchQueue.global().async {
    while let line = readLine() {
        if line.utf8.count > 1024 * 1024 { exit(65) }
        guard let data = line.data(using: .utf8), let command = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
        DispatchQueue.main.async { handle(command) }
    }
    exit(0) // 父进程退出时，stdin EOF 结束脚本。
}
RunLoop.main.run()
