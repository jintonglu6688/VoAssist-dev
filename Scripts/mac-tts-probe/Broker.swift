import AVFoundation
import Foundation

final class NativeReader: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    let synth = AVSpeechSynthesizer()
    let emit: ([String: Any], Data) -> Void
    var id: String?
    init(emit: @escaping ([String: Any], Data) -> Void) { self.emit = emit; super.init(); synth.delegate = self }
    func start(_ command: [String: Any]) {
        guard let id = command["id"] as? String, let voiceID = command["voice"] as? String else { return }
        guard let voice = AVSpeechSynthesisVoice.speechVoices().first(where: { $0.identifier == voiceID }) else {
            emit(["id": id, "type": "error", "error": "原生列表中没有所选声音"], Data()); return
        }
        self.id = id
        let u = AVSpeechUtterance(string: command["text"] as? String ?? "")
        u.voice = voice; u.rate = 0.5
        synth.write(u) { [weak self] buffer in
            guard let self, self.id == id, let b = buffer as? AVAudioPCMBuffer, b.frameLength > 0 else { return }
            let n = Int(b.frameLength)
            let pcm: [Float]
            if let d = b.floatChannelData { pcm = Array(UnsafeBufferPointer(start: d[0], count: n)) }
            else if let d = b.int16ChannelData { pcm = (0..<n).map { Float(d[0][$0]) / 32768 } }
            else { self.emit(["id": id, "type": "error", "error": "探针暂不支持该 PCM 格式"], Data()); return }
            self.emit(["id": id, "type": "pcm", "sampleRate": b.format.sampleRate, "resolved": voice.identifier], pcm.withUnsafeBytes { Data($0) })
        }
    }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        if let id { emit(["id": id, "type": "done"], Data()) }; id = nil
    }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) {
        if let id { emit(["id": id, "type": "cancelled"], Data()) }; id = nil
    }
}

final class Session: NSObject, ProbeService {
    private let connection: NSXPCConnection
    private let queue = DispatchQueue(label: "voassist.probe.control")
    private var process: Process?
    private var input: FileHandle?
    private let script: String
    private lazy var native = NativeReader { [weak self] metadata, pcm in self?.emit(metadata, pcm) }
    init(connection: NSXPCConnection, script: String) { self.connection = connection; self.script = script }

    func emit(_ metadata: [String: Any], _ pcm: Data = Data()) {
        guard let data = try? JSONSerialization.data(withJSONObject: metadata) else { return }
        (connection.remoteObjectProxyWithErrorHandler { _ in } as? ProbeEvents)?.event(data, pcm: pcm)
    }
    func report(reply: @escaping (Data) -> Void) {
        queue.async {
            let result: [String: Any] = ["pid": getpid(), "uid": getuid(), "scriptPID": self.process?.processIdentifier ?? 0,
                "native": AVSpeechSynthesisVoice.speechVoices().map { ["id": $0.identifier, "name": $0.name, "lang": $0.language] }]
            reply(try! JSONSerialization.data(withJSONObject: result))
        }
    }
    func send(_ data: Data) {
        guard data.count <= 1024 * 1024,
              let command = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if command["op"] as? String == "native" {
            DispatchQueue.main.async { self.native.start(command) }; return
        }
        queue.async {
            do {
                try self.startScript()
                try self.input?.write(contentsOf: data + Data([10]))
            } catch { self.emit(["id": command["id"] ?? "", "type": "error", "error": error.localizedDescription]) }
        }
    }
    private func startScript() throws {
        if process?.isRunning == true { return }
        let p = Process(), stdin = Pipe(), stdout = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/swift"); p.arguments = [script]
        p.standardInput = stdin; p.standardOutput = stdout; p.standardError = FileHandle.standardError
        try p.run()
        process = p; input = stdin.fileHandleForWriting
        DispatchQueue.global().async { [weak self] in
            func read(_ n: Int) -> Data? {
                var data = Data()
                while data.count < n {
                    guard let part = try? stdout.fileHandleForReading.read(upToCount: n - data.count), !part.isEmpty else { return nil }
                    data.append(part)
                }
                return data
            }
            while let size = read(4) {
                let n = size.reduce(0) { ($0 << 8) | Int($1) }
                guard n > 0, n <= 1024 * 1024, let json = read(n),
                      let meta = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
                      let bytes = meta["bytes"] as? Int, bytes >= 0, bytes <= 4 * 1024 * 1024,
                      let pcm = read(bytes) else { break }
                self?.emit(meta, pcm)
            }
            try? stdout.fileHandleForReading.close()
        }
    }
    func restartScript(reply: @escaping () -> Void) {
        queue.async { self.stopScript(); reply() }
    }
    private func stopScript() {
        try? input?.close(); input = nil
        if let process, process.isRunning { process.terminate(); process.waitUntilExit() }
        process = nil
    }
    func close() { queue.async { self.stopScript() } }
}

final class Delegate: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
        // 仅为隔离探针；正式全局服务还须验证对端签名身份，而非只检查 uid。
        guard c.effectiveUserIdentifier == getuid(), CommandLine.arguments.count == 2 else { return false }
        let session = Session(connection: c, script: CommandLine.arguments[1])
        c.exportedInterface = NSXPCInterface(with: ProbeService.self); c.exportedObject = session
        c.remoteObjectInterface = NSXPCInterface(with: ProbeEvents.self)
        c.invalidationHandler = { session.close() }; c.resume(); return true
    }
}
let delegate = Delegate()
let listener = NSXPCListener(machServiceName: probeServiceName)
listener.delegate = delegate; listener.resume(); RunLoop.main.run()
