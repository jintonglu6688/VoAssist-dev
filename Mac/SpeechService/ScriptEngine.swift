import Foundation

/// 服务进程内共享唯一的 Swift 宿主；逻辑实例和请求编号彼此独立。
final class ScriptEngine {
    static let shared = ScriptEngine()
    private let control = DispatchQueue(label: "voassist.script.control")
    private let lock = NSLock()
    private var requests: [String: SpeechInbox] = [:]
    private var process: Process?
    private var input: FileHandle?
    private var epoch = UUID()

    private func start() throws {
        if process?.isRunning == true { return }
        guard let executable = ServicePaths.executableURL else {
            throw SpeechBackendError(L10n.text("无法确定语音服务所在路径，请重新打开助手。"))
        }
        let script = executable.deletingLastPathComponent().appendingPathComponent("TTSService.swift")
        guard FileManager.default.fileExists(atPath: script.path) else {
            throw SpeechBackendError(L10n.text("缺少语音脚本，请重新安装完整的旁白助手。"))
        }
        let task = Process(), stdin = Pipe(), stdout = Pipe(), stderrPipe = Pipe()
        let generation = UUID(); epoch = generation
        task.executableURL = URL(fileURLWithPath: "/usr/bin/swift"); task.arguments = [script.path]
        task.standardInput = stdin; task.standardOutput = stdout; task.standardError = stderrPipe
        // 必须持续排空 stderr，避免工具链报错堵塞子进程。日志不含朗读内容。
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            DiagnosticLog.write("Swift host: " + String(decoding: data.prefix(2048), as: UTF8.self))
        }
        task.terminationHandler = { [weak self] task in
            self?.control.async {
                guard let self, self.epoch == generation else { return }
                self.process = nil; self.input = nil
                self.failAll(L10n.text("Swift 语音进程已退出（\(task.terminationStatus)）。请检查 Xcode Command Line Tools；下次请求会重新启动。"))
            }
        }
        try task.run(); process = task; input = stdin.fileHandleForWriting
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            func read(_ count: Int) -> Data? {
                var data = Data()
                while data.count < count {
                    guard let next = try? stdout.fileHandleForReading.read(upToCount: count - data.count), !next.isEmpty else { return nil }
                    data.append(next)
                }
                return data
            }
            while let size = read(4) {
                let count = size.reduce(0) { $0 << 8 | Int($1) }
                guard count > 0, count <= 1024 * 1024, let metadata = read(count),
                      let value = try? JSONSerialization.jsonObject(with: metadata) as? [String: Any],
                      let bytes = value["bytes"] as? Int, bytes >= 0, bytes <= 4 * 1024 * 1024,
                      let pcm = read(bytes), let id = value["id"] as? String, let type = value["type"] as? String else {
                    self?.control.async { [weak self] in if self?.epoch == generation { self?.stop(reason: L10n.text("语音脚本返回了无效数据。")) } }; break
                }
                self?.lock.lock(); let inbox = self?.requests[id]; self?.lock.unlock()
                guard let inbox else { continue } // 取消或旧进程的迟到数据不进入下一句。
                var samples: [Float] = []
                if type == "pcm" {
                    guard bytes.isMultiple(of: 4), value["sampleRate"] as? Int == SystemVoice.sampleRate else {
                        inbox.push(.init(terminal: "error", error: L10n.text("语音脚本 PCM 格式不正确。"))); continue
                    }
                    samples = [Float](repeating: 0, count: bytes / 4)
                    _ = samples.withUnsafeMutableBytes { pcm.copyBytes(to: $0) }
                    guard samples.allSatisfy(\.isFinite) else { inbox.push(.init(terminal: "error", error: L10n.text("语音脚本返回无效采样。"))); continue }
                }
                let terminal = ["done", "cancelled", "error", "voices"].contains(type) ? type : nil
                let accepted = inbox.push(.init(samples: samples, segment: value["segment"] as? Int ?? 0,
                                               terminal: terminal, error: value["error"] as? String,
                                               metadata: type == "voices" ? metadata : nil))
                if !accepted {
                    // 保留 inbox 中的溢出错误，让消费者收到错误后退出等待。
                    self?.sendControl(["op": "cancel", "id": id])
                }
            }
            try? stdout.fileHandleForReading.close()
        }
    }

    func begin(_ command: [String: Any]) -> (String, SpeechInbox) {
        let id = UUID().uuidString, inbox = SpeechInbox()
        lock.lock(); requests[id] = inbox; lock.unlock()
        control.async {
            do {
                try self.start()
                var value = command; value["id"] = id
                let data = try JSONSerialization.data(withJSONObject: value) + Data([10])
                guard data.count <= 1024 * 1024 else { throw SpeechBackendError(L10n.text("朗读文本过长，请分段后重试。")) }
                try self.input?.write(contentsOf: data)
            } catch { inbox.push(.init(terminal: "error", error: error.localizedDescription)) }
        }
        return (id, inbox)
    }
    func finish(_ id: String) { lock.lock(); requests.removeValue(forKey: id)?.abandon(); lock.unlock() }
    func cancel(_ id: String) {
        finish(id)
        sendControl(["op": "cancel", "id": id])
    }
    func release(_ instance: String) { sendControl(["op": "release", "id": UUID().uuidString, "instance": instance]) }
    private func sendControl(_ command: [String: Any]) {
        control.async { if let data = try? JSONSerialization.data(withJSONObject: command) { try? self.input?.write(contentsOf: data + Data([10])) } }
    }
    func restart() { control.async { self.stop(reason: L10n.text("语音服务正在重启，请重新朗读。")) } }
    private func failAll(_ message: String) {
        lock.lock(); let pending = requests.values; requests = [:]; lock.unlock()
        for inbox in pending { inbox.push(.init(terminal: "error", error: message)) }
    }
    private func stop(reason: String) {
        epoch = UUID()
        try? input?.close(); input = nil
        if let process, process.isRunning { process.terminate() }
        process = nil; failAll(reason)
    }
}
