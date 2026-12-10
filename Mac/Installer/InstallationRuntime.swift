import AppKit
import Security
import Darwin

struct InstallerProcess: Equatable {
    let pid: Int32
    let parent: Int32
    let uid: UInt32
    let executable: String
    var startTime: String = ""
    var arguments: [String] = []
}

enum InstallationRuntime {
    static let serviceLabel = "com.zdyi.voassist.mac.voice.speech"

    @discardableResult static func command(_ path: String, _ arguments: [String], check: Bool = true) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run(); process.waitUntilExit()
        if check && process.terminationStatus != 0 {
            throw InstallFailure(L10n.text("操作失败：\(path)（\(process.terminationStatus)）"))
        }
        return process.terminationStatus
    }

    static func team(_ url: URL) throws -> String {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else {
            throw InstallFailure(L10n.text("无法读取应用签名。"))
        }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let values = information as? [String: Any],
              let team = values[kSecCodeInfoTeamIdentifier as String] as? String, !team.isEmpty else {
            throw InstallFailure(L10n.text("应用必须使用有效证书签名。"))
        }
        return team
    }

    static func verify(_ app: URL, expectedTeam: String) throws {
        try AssistantInstallation.checkStructure(app)
        try command("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
        let components = ["", "Contents/PlugIns/VoAssistMacVoice.appex",
            "Contents/PlugIns/VoAssistMacVoice.appex/Contents/XPCServices/VoAssistNativeSpeechService.xpc",
            "Contents/Library/VoAssistSpeech/VoAssistSpeechService"]
        for component in components {
            guard try team(app.appendingPathComponent(component)) == expectedTeam else {
                throw InstallFailure(L10n.text("安装包或已有应用的签名团队不一致，已取消安装。"))
            }
        }
    }

    static func executable(_ pid: Int32) -> String {
        var buffer = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return "" }
        return String(cString: buffer)
    }

    static func arguments(_ pid: Int32) -> [String] {
        // KERN_PROCARGS2 保留参数边界，路径含空格时也不会误匹配其他脚本。
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &bytes, &size, nil, 0) == 0 else { return [] }
        let count = bytes.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        var offset = MemoryLayout<Int32>.size
        while offset < size && bytes[offset] != 0 { offset += 1 }
        while offset < size && bytes[offset] == 0 { offset += 1 }
        var result: [String] = []
        for _ in 0..<max(0, count) {
            let start = offset
            while offset < size && bytes[offset] != 0 { offset += 1 }
            guard offset < size else { break }
            result.append(String(decoding: bytes[start..<offset], as: UTF8.self))
            offset += 1
        }
        return result
    }

    static func processes() throws -> [InstallerProcess] {
        let process = Process(); let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-axo", "pid=,ppid=,uid="]
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw InstallFailure(L10n.text("无法检查旧版进程，已取消安装。")) }
        return String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { line in
            let parts = line.split(whereSeparator: { $0.isWhitespace })
            guard parts.count == 3, let pid = Int32(parts[0]), let parent = Int32(parts[1]), let uid = UInt32(parts[2]) else { return nil }
            var info = proc_bsdinfo()
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0,
                  info.pbi_uid == uid else { return nil }
            let path = executable(pid)
            return InstallerProcess(pid: pid, parent: parent, uid: uid, executable: path,
                                    startTime: "\(info.pbi_start_tvsec):\(info.pbi_start_tvusec)",
                                    arguments: ["swift", "swift-frontend"].contains(URL(fileURLWithPath: path).lastPathComponent) ? arguments(pid) : [])
        }
    }

    static func ownedProcesses(_ snapshot: [InstallerProcess], app: URL, uid: UInt32) -> [InstallerProcess] {
        let paths = Set(AssistantInstallation.requiredFiles.prefix(4).map { app.appendingPathComponent($0).path })
        let script = app.appendingPathComponent("Contents/Library/VoAssistSpeech/TTSService.swift").path
        var owned = snapshot.filter {
            $0.uid == uid && (paths.contains($0.executable) ||
                (["swift", "swift-frontend"].contains(URL(fileURLWithPath: $0.executable).lastPathComponent) && $0.arguments.contains(script)))
        }
        // 仅跟踪语音服务的解释器子进程，不跟踪主 App 打开的其他应用。
        var parents = Set(owned.filter { $0.executable != app.appendingPathComponent(AssistantInstallation.requiredFiles[0]).path }.map(\.pid))
        while true {
            let children = snapshot.filter {
                $0.uid == uid && parents.contains($0.parent) && !parents.contains($0.pid)
                && ["swift", "swift-frontend"].contains(URL(fileURLWithPath: $0.executable).lastPathComponent)
            }
            if children.isEmpty { break }
            owned += children; parents.formUnion(children.map(\.pid))
        }
        return owned
    }

    static func stopRegisteredService() throws {
        let job = "gui/\(getuid())/\(serviceLabel)"
        if try command("/bin/launchctl", ["print", job], check: false) == 0 {
            try command("/bin/launchctl", ["bootout", job])
        }
    }

    static func stop(app: URL, status: (String) -> Void,
                     stopJob: () throws -> Void = stopRegisteredService) throws {
        let original = ownedProcesses(try processes(), app: app, uid: getuid())
        status(L10n.text("退出旧助手…"))
        let mainPath = app.appendingPathComponent(AssistantInstallation.requiredFiles[0]).path
        for process in original where process.executable == mainPath {
            if let running = NSRunningApplication(processIdentifier: process.pid) { _ = running.terminate() }
        }
        status(L10n.text("停止语音服务…"))
        try stopJob()
        // 每次发信号前复核 PID、所属用户和可执行路径，避免误伤其他程序。
        func survivors() throws -> [InstallerProcess] {
            let current = try processes()
            return current.filter { now in original.contains { $0.pid == now.pid && $0.uid == now.uid && $0.executable == now.executable && $0.startTime == now.startTime } }
        }
        for process in try survivors() where process.executable != mainPath { kill(process.pid, SIGTERM) }
        for _ in 0..<30 {
            if try survivors().isEmpty { break }
            Thread.sleep(forTimeInterval: 0.1)
        }
        status(L10n.text("清理残留进程…"))
        for process in try survivors() { kill(process.pid, SIGKILL) }
        for _ in 0..<20 {
            if try survivors().isEmpty { break }
            Thread.sleep(forTimeInterval: 0.1)
        }
        guard try survivors().isEmpty,
              ownedProcesses(try processes(), app: app, uid: getuid()).isEmpty else {
            throw InstallFailure(L10n.text("旧版进程仍在运行。请确认旁白已切换到系统内置语音，然后重试。"))
        }
    }
}
