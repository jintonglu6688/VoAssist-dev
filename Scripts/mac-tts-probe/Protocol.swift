import Foundation

// 可行性探针专用协议，与正式助手的服务标识和接口分离。
@objc protocol ProbeService {
    func report(reply: @escaping (Data) -> Void)
    func send(_ command: Data)
    func restartScript(reply: @escaping () -> Void)
}
@objc protocol ProbeEvents {
    func event(_ metadata: Data, pcm: Data)
}
let probeServiceName = "com.yxycode17.voassist.architecture-probe"
