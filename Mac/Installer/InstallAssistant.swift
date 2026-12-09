import Foundation

func installAssistant(_ payload: URL, in applications: URL) throws -> URL {
    let files = FileManager.default
    let target = applications.appendingPathComponent("旁白助手.app", isDirectory: true)
    let legacy = applications.appendingPathComponent("VoAssistMac.app", isDirectory: true)
    func alreadyInstalled(_ url: URL) -> CocoaError {
        CocoaError(.fileWriteFileExists, userInfo: [NSLocalizedDescriptionKey: "“应用程序”中已有“\(url.lastPathComponent)”。请先在已有助手的“使用说明与诊断 → 后台服务”中卸载后台服务，再决定是否将旧应用移到废纸篓。"])
    }
    for existing in [target, legacy] where files.fileExists(atPath: existing.path) {
        throw alreadyInstalled(existing)
    }

    let staging = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
    defer { try? files.removeItem(at: staging) }
    let unpack = Process()
    unpack.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
    unpack.arguments = ["-x", "-k", payload.path, staging.path]
    try unpack.run()
    unpack.waitUntilExit()
    let app = staging.appendingPathComponent(target.lastPathComponent, isDirectory: true)
    guard unpack.terminationStatus == 0, Bundle(url: app)?.bundleIdentifier == "com.zdyi.voassist.mac" else {
        throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "安装包不完整，请重新下载。"])
    }
    // 服务和脚本必须随 App 一起部署，不能安装只有 UI 的不完整包。
    let service = app.appendingPathComponent("Contents/Library/VoAssistSpeech/VoAssistSpeechService")
    let native = app.appendingPathComponent("Contents/PlugIns/VoAssistMacVoice.appex/Contents/XPCServices/VoAssistNativeSpeechService.xpc/Contents/MacOS/VoAssistNativeSpeechService")
    let script = app.appendingPathComponent("Contents/Library/VoAssistSpeech/TTSService.swift")
    let agent = app.appendingPathComponent("Contents/Library/LaunchAgents/com.zdyi.voassist.mac.voice.speech.plist")
    guard files.isExecutableFile(atPath: native.path), files.isExecutableFile(atPath: service.path), files.isReadableFile(atPath: script.path),
          let data = try? Data(contentsOf: agent),
          let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
          plist["BundleProgram"] as? String == "Contents/Library/VoAssistSpeech/VoAssistSpeechService" else {
        throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "安装包缺少内嵌语音服务、后台服务或脚本，请重新下载完整安装器。"])
    }
    // Publish the complete bundle atomically, even if two installers run at once.
    guard renamex_np(app.path, target.path, UInt32(RENAME_EXCL)) == 0 else {
        let code = errno
        if code == EEXIST { throw alreadyInstalled(target) }
        if code == EACCES || code == EPERM {
            throw CocoaError(.fileWriteNoPermission, userInfo: [NSLocalizedDescriptionKey: "当前账户没有权限安装到系统“应用程序”文件夹。请使用具有安装权限的管理员账户运行安装器。"])
        }
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
    }
    return target
}
