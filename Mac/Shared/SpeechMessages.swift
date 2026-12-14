import Foundation

/// IPC 版本独立于方案文件格式；升级后旧客户端会得到明确的兼容性错误。
enum SpeechServiceIdentity {
    static let name = "com.zdyi.voassist.mac.voice.speech"
    static let nativeName = "com.zdyi.voassist.mac.voice.native"
    static let plist = name + ".plist"
    static let version = 1
}

/// 接收音频的有界队列；读线程等待时，XPC 和管道读线程仍可接收取消、错误与完成。
final class SpeechInbox {
    struct Event {
        var samples: [Float] = []
        var segment = 0
        var terminal: String?
        var error: String?
        var metadata: Data?
    }
    private let condition = NSCondition()
    private var events: [Event] = []
    private var bytes = 0
    private var closed = false
    private var ping = false

    @discardableResult func push(_ event: Event) -> Bool {
        condition.lock(); defer { condition.unlock() }
        guard !closed else { return false }
        bytes += event.samples.count * 4
        if bytes > 4 * 1024 * 1024 {
            events = [Event(terminal: "error", error: L10n.text("语音接收缓冲已满，请缩短文本后重试。"))]
            bytes = 0; closed = true; condition.broadcast(); return false
        }
        events.append(event)
        if event.terminal != nil { closed = true }
        condition.broadcast(); return true
    }
    func next(timeout: TimeInterval = 0.02) -> Event? {
        condition.lock(); defer { condition.unlock() }
        if events.isEmpty && !closed && !ping { _ = condition.wait(until: Date().addingTimeInterval(timeout)) }
        ping = false
        guard !events.isEmpty else { return nil }
        let event = events.removeFirst(); bytes -= event.samples.count * 4
        return event
    }
    func wake() { condition.lock(); ping = true; condition.broadcast(); condition.unlock() }
    func abandon() { condition.lock(); events = []; bytes = 0; closed = true; condition.broadcast(); condition.unlock() }
}
