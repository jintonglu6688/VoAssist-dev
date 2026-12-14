import Foundation

final class Receiver: NSObject, SpeechPlayback {
    let lock = NSLock()
    var frames = 0
    var peak: Float = 0
    var started = ProcessInfo.processInfo.systemUptime
    var firstSoundMs: Double?
    func append(_ data: Data, generation: Int, reply: @escaping (Bool) -> Void) {
        var pcm = [Float](repeating: 0, count: data.count / 4)
        _ = pcm.withUnsafeMutableBytes { data.copyBytes(to: $0) }
        let chunkPeak = pcm.map { abs($0) }.max() ?? 0
        lock.lock()
        frames += pcm.count; peak = max(peak, chunkPeak)
        if firstSoundMs == nil && chunkPeak > 0.001 { firstSoundMs = (ProcessInfo.processInfo.systemUptime - started) * 1000 }
        lock.unlock()
        reply(true)
    }
    func segment(_ value: Int, generation: Int) {}
    func reset() { lock.lock(); frames = 0; peak = 0; firstSoundMs = nil; started = ProcessInfo.processInfo.systemUptime; lock.unlock() }
    func latency() -> Double { lock.lock(); defer { lock.unlock() }; return firstSoundMs ?? -1 }
    func check() -> Bool { lock.lock(); defer { lock.unlock() }; return frames > 0 && peak > 0.001 }
}
let native = NSXPCConnection(serviceName: "com.zdyi.voassist.mac.voice.native")
let receiver = Receiver()
native.exportedInterface = NSXPCInterface(with: SpeechPlayback.self)
native.exportedObject = receiver
native.remoteObjectInterface = NSXPCInterface(with: SpeechRendering.self)
native.resume()
func fail(_ message: String) -> Never { fputs(message + "\n", stderr); exit(1) }
let proxy = native.remoteObjectProxyWithErrorHandler { fail($0.localizedDescription) } as! SpeechRendering
DispatchQueue.global().asyncAfter(deadline: .now() + 45) { fail("测试超时") }
let measuresLatency = CommandLine.arguments.contains("--latency")
let texts = measuresLatency ? [
    "打开设置", "打开 Settings", "关闭窗口", "关闭 Window", "返回桌面", "查看 Desktop",
    "打开文件", "打开 File", "保存方案", "保存 Profile", "切换页面", "切换 Page", "检查更新", "检查 Update"
] : ["打开设置", "打开 Settings"]
func run(_ index: Int) {
    if index == texts.count { native.invalidate(); exit(0) }
    receiver.reset()
    // 无 App Group：服务使用内置默认方案，不能读取或修改用户方案。
    proxy.render("<speak>\(texts[index])</speak>", schemeID: UUID(uuidString: "5A1C0000-0000-4000-8000-000000000001")!, generation: index + 1) {
        guard receiver.check() else { fail("第 \(index + 1) 句没有非静音音频") }
        print(String(format: "句 %02d | %@ | 首音 %.1f ms", index + 1, texts[index], receiver.latency()))
        // 前两句后留出充分预热时间，其余模拟连续切换短项目。
        DispatchQueue.global().asyncAfter(deadline: .now() + (index == 1 ? 2 : 0.2)) { run(index + 1) }
    }
}
proxy.hello(1) { error in
    if let error { fail(error) }
    run(0)
}
RunLoop.main.run()
