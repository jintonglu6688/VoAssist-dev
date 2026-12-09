import Foundation

final class Receiver: NSObject, SpeechPlayback {
    let lock = NSLock()
    var frames = 0
    var peak: Float = 0
    func append(_ data: Data, generation: Int, reply: @escaping (Bool) -> Void) {
        var pcm = [Float](repeating: 0, count: data.count / 4)
        _ = pcm.withUnsafeMutableBytes { data.copyBytes(to: $0) }
        lock.lock(); frames += pcm.count; peak = max(peak, pcm.map { abs($0) }.max() ?? 0); lock.unlock()
        reply(true)
    }
    func segment(_ value: Int, generation: Int) {}
    func reset() { lock.lock(); frames = 0; peak = 0; lock.unlock() }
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
proxy.hello(1) { error in
    if let error { fail(error) }
    // 无 App Group：服务使用内置默认方案，不能读取或修改用户方案。
    proxy.render("<speak>打开设置</speak>", schemeID: UUID(uuidString: "5A1C0000-0000-4000-8000-000000000001")!, generation: 1) {
        guard receiver.check() else { fail("纯中文没有非静音音频") }
        print("通过：普通中文方案在无后台服务访问权限时输出非静音音频")
        receiver.reset()
        proxy.render("<speak>打开 Settings</speak>", schemeID: UUID(uuidString: "5A1C0000-0000-4000-8000-000000000001")!, generation: 2) {
            guard receiver.check() else { fail("中英混合没有非静音音频") }
            print("通过：普通中英方案在无后台服务访问权限时输出非静音音频")
            native.invalidate()
            exit(0)
        }
    }
}
RunLoop.main.run()
