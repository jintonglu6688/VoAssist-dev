import Foundation
import AVFoundation

final class Client: NSObject, ProbeEvents {
    let connection = NSXPCConnection(machServiceName: probeServiceName)
    var proxy: ProbeService!
    var native: [[String: String]] = []
    var script: [[String: String]] = []
    var jobs: [[String: Any]] = []
    var results: [[String: Any]] = []
    var active: [String: Any] = [:]
    var frames = 0, chunks = 0, stale = 0
    var peak: Float = 0
    var rate = 0.0, first = 0.0, started = Date(), cancelledAt: Date?
    var didRestart = false
    var brokerPID = 0, scriptPID = 0
    let phrases = ["zh-CN": "你好，这是语音合成测试。", "ja-JP": "こんにちは。音声のテストです。", "en-US": "Hello, this is a speech synthesis test."]
    func start() {
        connection.remoteObjectInterface = NSXPCInterface(with: ProbeService.self)
        connection.exportedInterface = NSXPCInterface(with: ProbeEvents.self)
        connection.exportedObject = self
        connection.resume()
        proxy = connection.remoteObjectProxyWithErrorHandler { e in self.fail("XPC: \(e)") } as? ProbeService
        proxy.report { data in
            DispatchQueue.main.async {
                guard let report = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let voices = report["native"] as? [[String: String]] else { self.fail("无效报告"); return }
                self.native = voices; self.brokerPID = report["pid"] as? Int ?? 0
                self.send(["id": "catalogue", "op": "list", "refresh": true])
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now()+120) { self.fail("整体测试超时") }
    }
    func send(_ value: [String: Any]) { proxy.send(try! JSONSerialization.data(withJSONObject: value)) }
    func event(_ metadata: Data, pcm: Data) {
        DispatchQueue.main.async { self.consume(metadata, pcm) }
    }
    func consume(_ metadata: Data, _ pcm: Data) {
        guard let meta = try? JSONSerialization.jsonObject(with: metadata) as? [String: Any], let type = meta["type"] as? String else { fail("协议错误"); return }
        if type == "voices" {
            guard let voices = meta["voices"] as? [[String: String]] else { fail("声音列表错误"); return }
            if didRestart {
                guard Set(voices.compactMap { $0["id"] }) == Set(script.compactMap { $0["id"] }) else { fail("重启后的声音列表不一致"); return }
                proxy.report { data in DispatchQueue.main.async {
                    let report = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
                    let nextPID = report["scriptPID"] as? Int ?? 0
                    guard nextPID != 0, nextPID != self.scriptPID else { self.fail("脚本没有实际重启"); return }
                    self.finish(nextPID)
                } }
                return
            }
            if CommandLine.arguments.contains("--catalogue-only") {
                let result: [String: Any] = ["ok": !voices.isEmpty, "brokerPID": brokerPID, "nativeCount": native.count, "scriptCount": voices.count]
                FileHandle.standardOutput.write(try! JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]))
                connection.invalidate(); exit(voices.isEmpty ? 1 : 0)
            }
            script = voices
            let ids = Set(native.compactMap { $0["id"] })
            for lang in ["zh-CN", "ja-JP", "en-US"] {
                if let v = voices.sorted(by: { $0["id"]! < $1["id"]! }).first(where: { $0["lang"] == lang && !ids.contains($0["id"]!) }) {
                    jobs.append(["op": "speak", "voice": v["id"]!, "text": phrases[lang]!, "label": "script-\(lang)"])
                }
                if let v = native.sorted(by: { $0["id"]! < $1["id"]! }).first(where: { $0["lang"] == lang && $0["name"] != "Bells" }) {
                    jobs.append(["op": "native", "voice": v["id"]!, "text": phrases[lang]!, "label": "native-\(lang)"])
                }
            }
            guard let candidate = jobs.first(where: { $0["op"] as? String == "speak" }) else { fail("没有脚本独有声音，无法验证"); return }
            for i in 1...5 {
                var long = candidate; long["text"] = String(repeating: candidate["text"] as! String, count: 400); long["cancel"] = true; long["label"] = "cancel-\(i)"; jobs.append(long)
                var short = candidate; short["label"] = "after-cancel-\(i)"; jobs.append(short)
            }
            jobs.append(["op": "speak", "voice": "voassist.probe.nonexistent", "text": "测试", "label": "missing-voice", "expectedError": true])
            next(); return
        }
        guard meta["id"] as? String == active["id"] as? String else { stale += 1; return }
        if type == "pcm" {
            guard pcm.count.isMultiple(of: 4) else { fail("PCM 长度错误"); return }
            var samples = [Float](repeating: 0, count: pcm.count / 4)
            _ = samples.withUnsafeMutableBytes { pcm.copyBytes(to: $0) }
            guard samples.allSatisfy(\.isFinite) else { fail("PCM 含无效数值"); return }
            frames += samples.count; chunks += 1
            peak = max(peak, samples.map { abs($0) }.max() ?? 0)
            rate = meta["sampleRate"] as? Double ?? 0
            if chunks == 1 { first = Date().timeIntervalSince(started)*1000 }
            if active["cancel"] as? Bool == true, cancelledAt == nil {
                cancelledAt = Date(); send(["id": active["id"]!, "op": "cancel"])
            }
            return
        }
        if ["done", "cancelled", "error"].contains(type) {
            let expected = active["expectedError"] as? Bool == true ? "error" : (active["cancel"] as? Bool == true ? "cancelled" : "done")
            guard type == expected else { fail("\(active["label"] ?? ""): 预期 \(expected)，收到 \(meta)"); return }
            if type == "done" && (frames == 0 || peak == 0) { fail("返回静音"); return }
            var r: [String: Any] = ["label": active["label"]!, "voice": active["voice"]!, "status": type, "frames": frames, "chunks": chunks, "peak": peak, "sampleRate": rate, "firstMs": first, "elapsedMs": Date().timeIntervalSince(started)*1000]
            if let cancelledAt { r["cancelMs"] = Date().timeIntervalSince(cancelledAt)*1000 }
            results.append(r); next()
        }
    }
    func next() {
        if jobs.isEmpty {
            proxy.report { data in DispatchQueue.main.async {
                let report = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
                self.scriptPID = report["scriptPID"] as? Int ?? 0
                self.proxy.restartScript { DispatchQueue.main.async {
                    self.didRestart = true
                    self.send(["id": "restarted", "op": "list", "refresh": true])
                } }
            } }; return
        }
        active = jobs.removeFirst(); active["id"] = UUID().uuidString; active["instance"] = "test"
        frames = 0; chunks = 0; peak = 0; first = 0; rate = 0; cancelledAt = nil; started = Date()
        send(active)
    }
    func finish(_ restartedPID: Int) {
        let result: [String: Any] = ["ok": true, "clientPID": getpid(), "brokerPID": brokerPID, "scriptPID": scriptPID, "restartedScriptPID": restartedPID, "nativeCount": native.count, "scriptCount": script.count, "staleFramesDiscarded": stale, "tests": results]
        FileHandle.standardOutput.write(try! JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]))
        connection.invalidate(); exit(0)
    }
    func fail(_ message: String) { fputs(message + "\n", stderr); connection.invalidate(); exit(1) }
}
if let index = CommandLine.arguments.firstIndex(of: "--resolve-voice"), CommandLine.arguments.count > index + 1 {
    let id = CommandLine.arguments[index + 1]
    let voice = AVSpeechSynthesisVoice(identifier: id)
    let result: [String: Any] = ["requested": id, "enumerated": AVSpeechSynthesisVoice.speechVoices().contains { $0.identifier == id },
                               "created": voice != nil, "resolved": voice?.identifier ?? ""]
    FileHandle.standardOutput.write(try! JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]))
    exit(0)
}
if CommandLine.arguments.contains("--direct-script") {
    let process = Process(), stdout = Pipe(), stderrPipe = Pipe()
    let option = CommandLine.arguments.firstIndex(of: "--direct-script")!
    let executable = CommandLine.arguments.count > option + 1 ? CommandLine.arguments[option + 1] : "/usr/bin/swift"
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = ["-e", "import AVFoundation; print(AVSpeechSynthesisVoice.speechVoices().count)"]
    process.standardOutput = stdout; process.standardError = stderrPipe
    var result: [String: Any] = [:]
    do {
        try process.run()
        DispatchQueue.global().asyncAfter(deadline: .now()+20) { if process.isRunning { process.terminate() } }
        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        let error = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        result = ["started": true, "exitCode": process.terminationStatus, "stdout": String(decoding: data, as: UTF8.self), "stderr": String(decoding: error, as: UTF8.self)]
    } catch { result = ["started": false, "error": error.localizedDescription] }
    FileHandle.standardOutput.write(try! JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]))
    exit(0)
}
let client = Client(); client.start(); RunLoop.main.run()
