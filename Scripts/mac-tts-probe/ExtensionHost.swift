import AVFoundation
import AudioToolbox
import Foundation

func cc(_ text: String) -> UInt32 { text.utf8.reduce(0) { ($0 << 8) | UInt32($1) } }
func fail(_ message: String) -> Never { fputs(message + "\n", stderr); exit(1) }
let description = AudioComponentDescription(componentType: cc("ausp"), componentSubType: cc("VtPr"), componentManufacturer: cc("YxyP"), componentFlags: 0, componentFlagsMask: 0)
AUAudioUnit.instantiate(with: description, options: .loadOutOfProcess) { unit, error in
    guard let unit else { fail("扩展加载失败：\(String(describing: error))") }
    DispatchQueue.global().async {
        let limit = Date().addingTimeInterval(30)
        var state = unit.fullState ?? [:]
        while (state["voices"] as? [[String: String]] ?? []).isEmpty && Date() < limit {
            Thread.sleep(forTimeInterval: 0.1); state = unit.fullState ?? [:]
        }
        let extensionPID = state["pid"] as? Int ?? 0
        guard extensionPID != 0, extensionPID != getpid() else { fail("未在独立进程加载扩展：\(state)") }
        let voices = state["voices"] as? [[String: String]] ?? []
        let native = Set(state["nativeIDs"] as? [String] ?? [])
        let provider = (unit.perform(NSSelectorFromString("speechVoices"))?.takeUnretainedValue() as? [AVSpeechSynthesisProviderVoice])?.first
        guard let provider, !voices.isEmpty else { fail("没有声音列表：\(state)") }
        do { try unit.allocateRenderResources() } catch { fail(error.localizedDescription) }
        let frames: AUAudioFrameCount = 512
        let list = AudioBufferList.allocate(maximumBuffers: 1)
        list[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: frames * 4, mData: malloc(Int(frames) * 4))
        var timestamp = AudioTimeStamp(); timestamp.mFlags = .sampleTimeValid
        let render = unit.renderBlock
        var results: [[String: Any]] = []
        var tests = [("zh-CN", "你好，这是语音扩展测试。", false), ("ja-JP", "こんにちは。音声のテストです。", false), ("en-US", "Hello, this is a speech extension test.", false)]
        tests += (1...5).map { _ in ("zh-CN", "你好，这是语音扩展测试。", true) }
        for (language, text, interrupt) in tests {
            guard let voice = voices.sorted(by: { $0["id"]! < $1["id"]! }).first(where: { $0["lang"] == language && !native.contains($0["id"]!) }) else { fail("缺少 \(language) 脚本独有声音") }
            unit.fullState = ["voice": voice["id"]!]
            if interrupt {
                let long = AVSpeechSynthesisProviderRequest(ssmlRepresentation: "<speak>\(String(repeating: text, count: 400))</speak>", voice: provider)
                _ = unit.perform(NSSelectorFromString("synthesizeSpeechRequest:"), with: long)
                let deadline = Date().addingTimeInterval(10)
                while (unit.fullState?["buffered"] as? Int ?? 0) == 0 && Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
                guard (unit.fullState?["buffered"] as? Int ?? 0) > 0 else { fail("打断测试未开始产生音频：request=\(unit.fullState?["request"] ?? "") ended=\(unit.fullState?["ended"] ?? false) error=\(unit.fullState?["error"] ?? "")") }
                _ = unit.perform(NSSelectorFromString("cancelSpeechRequest"))
                while (unit.fullState?["request"] as? String ?? "") != "" && Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
                guard (unit.fullState?["request"] as? String ?? "") == "" else { fail("扩展取消超时") }
            }
            let request = AVSpeechSynthesisProviderRequest(ssmlRepresentation: "<speak>\(text)</speak>", voice: provider)
            let previous = unit.fullState?["request"] as? String ?? ""
            let start = Date()
            _ = unit.perform(NSSelectorFromString("synthesizeSpeechRequest:"), with: request)
            // 代理的合成与渲染分属不同通道；先确认扩展已收到新请求。
            while Date().timeIntervalSince(start) < 10 {
                let state = unit.fullState ?? [:]
                if let current = state["request"] as? String, current != previous, !current.isEmpty { break }
                Thread.sleep(forTimeInterval: 0.01)
            }
            var peak: Float = 0, samples = 0, first: Double?, complete = false
            while Date().timeIntervalSince(start) < 20 {
                var flags = AudioUnitRenderActionFlags()
                list[0].mDataByteSize = frames * 4
                let status = render(&flags, &timestamp, frames, 0, list.unsafeMutablePointer, nil)
                guard status == noErr else { fail("渲染失败：\(status)") }
                timestamp.mSampleTime += Double(frames)
                let n = Int(list[0].mDataByteSize) / 4
                let data = list[0].mData!.assumingMemoryBound(to: Float.self)
                for i in 0..<n { peak = max(peak, abs(data[i])) }
                samples += n
                if peak > 0 && first == nil { first = Date().timeIntervalSince(start)*1000 }
                if flags.contains(.offlineUnitRenderAction_Complete) { complete = true; break }
                Thread.sleep(forTimeInterval: 0.005)
            }
            guard complete, peak > 0, samples < 22050 * 10 else { fail("没有完整非静音 PCM：complete=\(complete) peak=\(peak) frames=\(samples) error=\(unit.fullState?["error"] ?? "") buffered=\(unit.fullState?["buffered"] ?? -1)") }
            results.append(["voice": voice["id"]!, "language": language, "framesIncludingSilence": samples, "peak": peak, "firstSoundMs": first!, "complete": complete, "afterCancel": interrupt])
        }
        _ = unit.perform(NSSelectorFromString("cancelSpeechRequest"))
        unit.deallocateRenderResources()
        let report: [String: Any] = ["ok": true, "hostPID": getpid(), "extensionPID": extensionPID, "voiceCount": voices.count, "tests": results]
        FileHandle.standardOutput.write(try! JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]))
        exit(0)
    }
}
DispatchQueue.main.asyncAfter(deadline: .now()+100) { fail("扩展测试超时") }
RunLoop.main.run()
