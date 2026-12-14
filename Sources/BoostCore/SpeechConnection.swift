#if os(macOS)
import Foundation

/// 连接回调只管理自己的连接。请求失败由各自的代理回调交给原来的朗读任务。
final class SpeechConnection {
    private let lock = NSLock()
    private var current: NSXPCConnection?

    func acquire(_ make: () -> NSXPCConnection) -> NSXPCConnection {
        lock.lock()
        defer { lock.unlock() }
        if let current { return current }
        let connection = make()
        let lost = { [weak self, weak connection] in
            guard let connection else { return }
            self?.invalidate(connection)
        }
        connection.interruptionHandler = lost
        connection.invalidationHandler = lost
        current = connection
        connection.resume()
        return connection
    }

    func invalidate(_ source: NSXPCConnection? = nil) {
        lock.lock()
        guard let connection = current, source == nil || source === connection else {
            lock.unlock()
            return
        }
        current = nil
        lock.unlock()
        connection.interruptionHandler = nil
        connection.invalidationHandler = nil
        connection.invalidate()
    }

    deinit { invalidate() }
}
#endif
