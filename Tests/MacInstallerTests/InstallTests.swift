import XCTest

final class InstallTests: XCTestCase {
    func testInstallPreservesExistingBundleAndRejectsBrokenPayload() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? files.removeItem(at: root) }
        let app = root.appendingPathComponent("旁白助手.app", isDirectory: true)
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        try files.createDirectory(at: contents, withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": "com.zdyi.voassist.mac", "CFBundlePackageType": "APPL"]
        try PropertyListEncoder().encode(info).write(to: contents.appendingPathComponent("Info.plist"))
        let helper = contents.appendingPathComponent("Library/VoAssistSpeech", isDirectory: true)
        let agents = contents.appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        try files.createDirectory(at: helper, withIntermediateDirectories: true)
        try files.createDirectory(at: agents, withIntermediateDirectories: true)
        let native = contents.appendingPathComponent("PlugIns/VoAssistMacVoice.appex/Contents/XPCServices/VoAssistNativeSpeechService.xpc/Contents/MacOS/VoAssistNativeSpeechService")
        try files.createDirectory(at: native.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: native)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: native.path)
        let executable = helper.appendingPathComponent("VoAssistSpeechService")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: executable)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        try Data("// 测试脚本".utf8).write(to: helper.appendingPathComponent("TTSService.swift"))
        let agent = ["BundleProgram": "Contents/Library/VoAssistSpeech/VoAssistSpeechService"]
        try PropertyListEncoder().encode(agent).write(to: agents.appendingPathComponent("com.zdyi.voassist.mac.voice.speech.plist"))
        let applications = root.appendingPathComponent("Applications", isDirectory: true)
        try files.createDirectory(at: applications, withIntermediateDirectories: false)
        let archive = root.appendingPathComponent("payload.zip")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        zip.arguments = ["-c", "-k", "--keepParent", app.path, archive.path]
        try zip.run()
        zip.waitUntilExit()
        XCTAssertEqual(zip.terminationStatus, 0)

        let installed = try installAssistant(archive, in: applications)
        XCTAssertEqual(installed.lastPathComponent, "旁白助手.app")
        let marker = installed.appendingPathComponent("existing")
        try Data([42]).write(to: marker)
        XCTAssertThrowsError(try installAssistant(archive, in: applications)) { error in
            XCTAssertEqual((error as NSError).code, NSFileWriteFileExistsError)
        }
        XCTAssertEqual(try Data(contentsOf: marker), Data([42]))

        let legacy = applications.appendingPathComponent("VoAssistMac.app", isDirectory: true)
        try files.moveItem(at: installed, to: legacy)
        XCTAssertThrowsError(try installAssistant(archive, in: applications)) { error in
            XCTAssertEqual((error as NSError).code, NSFileWriteFileExistsError)
            XCTAssertTrue(error.localizedDescription.contains("VoAssistMac.app"))
        }
        XCTAssertFalse(files.fileExists(atPath: installed.path))
        XCTAssertEqual(try Data(contentsOf: legacy.appendingPathComponent("existing")), Data([42]))
        try files.removeItem(at: legacy)
        // 任一必需组件漏打包，均不能将不完整 App 发布到目标目录。
        for (index, missing) in [native, helper.appendingPathComponent("TTSService.swift")].enumerated() {
            let original = try Data(contentsOf: missing)
            try files.removeItem(at: missing)
            let incomplete = root.appendingPathComponent("incomplete-\(index).zip")
            let pack = Process()
            pack.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            pack.arguments = ["-c", "-k", "--keepParent", app.path, incomplete.path]
            try pack.run(); pack.waitUntilExit()
            XCTAssertEqual(pack.terminationStatus, 0)
            XCTAssertThrowsError(try installAssistant(incomplete, in: applications)) { error in
                XCTAssertEqual((error as NSError).code, NSFileReadCorruptFileError)
            }
            XCTAssertFalse(files.fileExists(atPath: installed.path))
            try original.write(to: missing)
            try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: missing.path)
        }
        try Data("invalid".utf8).write(to: archive)
        XCTAssertThrowsError(try installAssistant(archive, in: applications))
        XCTAssertFalse(files.fileExists(atPath: installed.path))
    }
}
