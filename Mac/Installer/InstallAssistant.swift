import Foundation
import Darwin

struct InstallFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}

/// 所有副作用都在用户确认后调用；可注入验证和停服操作进行隔离测试。
enum AssistantInstallation {
    static let appName = "旁白助手.app"
    static let requiredFiles = [
        "Contents/MacOS/旁白助手",
        "Contents/PlugIns/VoAssistMacVoice.appex/Contents/MacOS/VoAssistMacVoice",
        "Contents/PlugIns/VoAssistMacVoice.appex/Contents/XPCServices/VoAssistNativeSpeechService.xpc/Contents/MacOS/VoAssistNativeSpeechService",
        "Contents/Library/VoAssistSpeech/VoAssistSpeechService",
        "Contents/Library/VoAssistSpeech/TTSService.swift",
        "Contents/Library/LaunchAgents/com.zdyi.voassist.mac.voice.speech.plist"
    ]

    static func checkStructure(_ app: URL) throws {
        let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == "com.zdyi.voassist.mac",
              requiredFiles.allSatisfy({ FileManager.default.isReadableFile(atPath: app.appendingPathComponent($0).path) }) else {
            throw InstallFailure(L10n.text("应用不完整或不是旁白助手，请重新下载安装包。"))
        }
    }

    static func install(payload: URL, applications: URL,
                        verify: (URL) throws -> Void,
                        stop: (URL) throws -> Void,
                        status: (String) -> Void) throws -> URL {
        let fm = FileManager.default
        let target = applications.appendingPathComponent(appName)
        // 固定锁文件不删除，避免多个安装器对不同 inode 加锁。
        let lock = open(applications.appendingPathComponent(".voassist-install.lock").path,
                        O_CREAT | O_RDWR | O_NOFOLLOW, S_IRUSR | S_IWUSR)
        guard lock >= 0 else { throw InstallFailure(L10n.text("无法写入应用程序目录，请检查当前用户权限。")) }
        defer { close(lock) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw InstallFailure(L10n.text("另一个安装程序正在运行，请稍后重试。")) }
        defer { flock(lock, LOCK_UN) }
        status(L10n.text("检查安装包…"))
        try checkStructure(payload)
        try verify(payload)
        if fm.fileExists(atPath: applications.appendingPathComponent("VoAssistMac.app").path) {
            throw InstallFailure(L10n.text("检测到旧名 VoAssistMac.app，请先移除旧版后再安装。"))
        }
        let before = try identity(target)
        if before != nil { try checkStructure(target); try verify(target) }
        status(L10n.text("准备安装文件…"))
        let staging = applications.appendingPathComponent(".voassist-install-" + UUID().uuidString)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        var preserveStaging = false
        defer { if !preserveStaging { try? fm.removeItem(at: staging) } }
        let stagedApp = staging.appendingPathComponent(appName)
        try fm.copyItem(at: payload, to: stagedApp)
        try verify(stagedApp)
        try stop(target)
        guard try identity(target) == before else { throw InstallFailure(L10n.text("安装期间目标应用发生变化，请重新安装。")) }
        status(L10n.text("替换应用…"))
        let flags = before == nil ? UInt32(RENAME_EXCL) : UInt32(RENAME_SWAP)
        guard renamex_np(stagedApp.path, target.path, flags) == 0 else {
            throw InstallFailure(L10n.text("无法替换应用，原有应用已保留。") + " " + String(cString: strerror(errno)))
        }
        // 原子交换后旧版暂存在 staging，仅在校验通过后清理。
        do { try verify(target) } catch {
            let rollback = renamex_np(target.path, stagedApp.path, flags)
            if rollback != 0 {
                // 回滚异常时保留旧版，避免 defer 删除唯一可恢复的副本。
                preserveStaging = true
                throw InstallFailure(L10n.text("安装验证失败，请检查保留的恢复目录：\(staging.path)"))
            }
            throw error
        }
        return target
    }

    private static func identity(_ url: URL) throws -> String? {
        var info = stat()
        if lstat(url.path, &info) != 0 {
            if errno == ENOENT { return nil }
            throw InstallFailure(String(cString: strerror(errno)))
        }
        guard (info.st_mode & S_IFMT) == S_IFDIR else {
            throw InstallFailure(L10n.text("目标路径不是应用目录，或是符号链接，已取消安装。"))
        }
        return "\(info.st_dev):\(info.st_ino)"
    }
}
