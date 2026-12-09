import Foundation
import MachO

/// SMAppService 的 BundleProgram 可使 argv[0] 为相对路径，且工作目录为 /。
/// 资源定位必须使用 dyld 提供的可执行文件路径，不能以 argv[0] 推导。
enum ServicePaths {
    static let executableURL: URL? = {
        var size: UInt32 = 0
        _ = _NSGetExecutablePath(nil, &size)
        guard size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(size))
        guard _NSGetExecutablePath(&buffer, &size) == 0 else { return nil }
        return URL(fileURLWithPath: String(cString: buffer)).resolvingSymlinksInPath()
    }()

    static let appURL: URL? = {
        guard var path = executableURL else { return nil }
        while path.path != "/" {
            if path.pathExtension == "app" { return path }
            path.deleteLastPathComponent()
        }
        return nil
    }()
}
