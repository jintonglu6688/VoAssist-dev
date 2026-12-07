import Foundation

func installAssistant(_ payload: URL, in applications: URL) throws -> URL {
    let files = FileManager.default
    let target = applications.appendingPathComponent("旁白助手.app", isDirectory: true)
    let legacy = applications.appendingPathComponent("VoAssistMac.app", isDirectory: true)
    func alreadyInstalled(_ url: URL) -> CocoaError {
        CocoaError(.fileWriteFileExists, userInfo: [NSLocalizedDescriptionKey: "“应用程序”中已有“\(url.lastPathComponent)”。请先在访达中确认已有应用，再决定是否将它移到废纸篓。"])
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
