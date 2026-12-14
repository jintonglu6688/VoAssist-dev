import XCTest
import Darwin

final class InstallTests: XCTestCase {
    var root: URL!
    var payload: URL!
    var apps: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        apps = root.appendingPathComponent("Applications")
        payload = root.appendingPathComponent("Payload.app")
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        try makeApp(payload, version: "new")
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }
    func makeApp(_ url: URL, version: String, files: [String] = AssistantInstallation.Layout.current.requiredFiles) throws {
        for file in files {
            let path = url.appendingPathComponent(file)
            try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(version.utf8).write(to: path)
        }
        let info = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.zdyi.voassist.mac", "CFBundleVersion": version], format: .xml, options: 0)
        try info.write(to: url.appendingPathComponent("Contents/Info.plist"))
    }
    func version(_ url: URL) throws -> String {
        try String(contentsOf: url.appendingPathComponent(AssistantInstallation.mainExecutable), encoding: .utf8)
    }
    var target: URL { apps.appendingPathComponent(AssistantInstallation.appName) }
    // 固定旧版发布结构，不能从新版安装器的清单生成。
    private let oldFiles = [
        "Contents/MacOS/旁白助手",
        "Contents/PlugIns/VoAssistMacVoice.appex/Contents/MacOS/VoAssistMacVoice",
        "Contents/PlugIns/VoAssistMacVoice.appex/Contents/XPCServices/VoAssistSpeechService.xpc/Contents/MacOS/VoAssistSpeechService"
    ]

    func testUpdateFromBuild40VerifiesBothLayoutsAndFindsOldXPC() throws {
        try makeApp(target, version: "40", files: oldFiles)
        var layouts: [AssistantInstallation.Layout] = []
        _ = try AssistantInstallation.install(payload: payload, applications: apps, verify: { _, layout in
            layouts.append(layout)
        }, stop: { app in
            let running = InstallerProcess(pid: 7, parent: 1, uid: 501, executable: app.appendingPathComponent(self.oldFiles[2]).path)
            XCTAssertEqual(InstallationRuntime.ownedProcesses([running], app: app, uid: 501), [running])
        }, status: { _ in })
        XCTAssertEqual(layouts, [.current, .build40, .current, .current])
        XCTAssertEqual(try version(target), "new")
    }

    func testBuild40CannotReplaceNewPayloadOrPassWithMissingXPC() throws {
        try makeApp(target, version: "40", files: oldFiles)
        XCTAssertThrowsError(try AssistantInstallation.Layout.validated(at: target))
        try FileManager.default.removeItem(at: target.appendingPathComponent(oldFiles[2]))
        XCTAssertThrowsError(try AssistantInstallation.install(payload: payload, applications: apps,
            verify: { _, _ in }, stop: { _ in XCTFail("Must not stop") }, status: { _ in }))
    }

    func testUntrustedBuild40DoesNotStopSpeech() throws {
        try makeApp(target, version: "40", files: oldFiles)
        XCTAssertThrowsError(try AssistantInstallation.install(payload: payload, applications: apps,
            verify: { _, layout in
                if layout == .build40 { throw InstallFailure("invalid old signature") }
            }, stop: { _ in XCTFail("Must not stop") }, status: { _ in }))
        XCTAssertEqual(try version(target), "40")
    }

    func testFirstInstallValidatesBeforeStopping() throws {
        var events: [String] = []
        let installed = try AssistantInstallation.install(payload: payload, applications: apps,
            verify: { _, _ in events.append("verify") }, stop: { _ in events.append("stop") }, status: { _ in })
        XCTAssertEqual(events, ["verify", "verify", "stop", "verify"])
        XCTAssertEqual(try version(installed), "new")
    }
    func testUpdatePreservesConfigurationAndRemovesTemporaryOldApp() throws {
        try makeApp(target, version: "old")
        let settings = root.appendingPathComponent("schemes.json")
        try Data("user settings".utf8).write(to: settings)
        _ = try AssistantInstallation.install(payload: payload, applications: apps, verify: { _, _ in }, stop: { _ in }, status: { _ in })
        XCTAssertEqual(try version(target), "new")
        XCTAssertEqual(try String(contentsOf: settings), "user settings")
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: apps.path)), [AssistantInstallation.appName, ".voassist-install.lock"])
    }
    func testIncompletePayloadNeverStopsServices() throws {
        try FileManager.default.removeItem(at: payload.appendingPathComponent(AssistantInstallation.script))
        XCTAssertThrowsError(try AssistantInstallation.install(payload: payload, applications: apps,
            verify: { _, _ in }, stop: { _ in XCTFail("Must not stop") }, status: { _ in }))
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
    }
    func testSignatureFailureNeverStopsServices() {
        XCTAssertThrowsError(try AssistantInstallation.install(payload: payload, applications: apps,
            verify: { _, _ in throw InstallFailure("invalid signature") }, stop: { _ in XCTFail("Must not stop") }, status: { _ in }))
    }
    func testStopFailureKeepsOldApp() throws {
        try makeApp(target, version: "old")
        XCTAssertThrowsError(try AssistantInstallation.install(payload: payload, applications: apps,
            verify: { _, _ in }, stop: { _ in throw InstallFailure("still running") }, status: { _ in }))
        XCTAssertEqual(try version(target), "old")
    }
    func testFinalVerificationFailureRollsBack() throws {
        try makeApp(target, version: "old")
        XCTAssertThrowsError(try AssistantInstallation.install(payload: payload, applications: apps,
            verify: { url, _ in if try url == self.target && self.version(url) == "new" { throw InstallFailure("damaged") } },
            stop: { _ in }, status: { _ in }))
        XCTAssertEqual(try version(target), "old")
    }
    func testFailedRollbackRetainsRecoveryDirectory() throws {
        try makeApp(target, version: "old")
        XCTAssertThrowsError(try AssistantInstallation.install(payload: payload, applications: apps,
            verify: { url, _ in
                if try url == self.target && self.version(url) == "new" {
                    try FileManager.default.removeItem(at: url)
                    throw InstallFailure("External removal prevents rollback")
                }
            }, stop: { _ in }, status: { _ in }))
        let staging = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: apps, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.hasPrefix(".voassist-install-") })
        XCTAssertEqual(try version(staging.appendingPathComponent(AssistantInstallation.appName)), "old")
    }
    func testRejectsSymlinkWithoutTouchingDestination() throws {
        try FileManager.default.createSymbolicLink(at: target, withDestinationURL: payload)
        XCTAssertThrowsError(try AssistantInstallation.install(payload: payload, applications: apps,
            verify: { _, _ in }, stop: { _ in XCTFail("Must not stop") }, status: { _ in }))
        XCTAssertEqual(try version(payload), "new")
    }
    func testConcurrentInstallRejectedBeforeStopping() throws {
        let fd = open(apps.appendingPathComponent(".voassist-install.lock").path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        XCTAssertGreaterThanOrEqual(fd, 0)
        defer { flock(fd, LOCK_UN); close(fd) }
        XCTAssertEqual(flock(fd, LOCK_EX | LOCK_NB), 0)
        XCTAssertThrowsError(try AssistantInstallation.install(payload: payload, applications: apps,
            verify: { _, _ in XCTFail("Must not validate") }, stop: { _ in XCTFail("Must not stop") }, status: { _ in }))
    }
    func testProcessSelectionExcludesOtherUsersAndUnrelatedApps() {
        let service = target.appendingPathComponent(AssistantInstallation.backgroundService).path
        let app = target.appendingPathComponent(AssistantInstallation.mainExecutable).path
        let processes = [
            InstallerProcess(pid: 1, parent: 0, uid: 501, executable: service),
            InstallerProcess(pid: 2, parent: 1, uid: 501, executable: "/usr/bin/swift-frontend"),
            InstallerProcess(pid: 3, parent: 0, uid: 502, executable: service),
            InstallerProcess(pid: 4, parent: 0, uid: 501, executable: service + "-other"),
            InstallerProcess(pid: 5, parent: 0, uid: 501, executable: app),
            InstallerProcess(pid: 6, parent: 5, uid: 501, executable: "/usr/bin/swift"),
            InstallerProcess(pid: 7, parent: 1, uid: 502, executable: "/usr/bin/swift"),
            InstallerProcess(pid: 8, parent: 0, uid: 501, executable: "/usr/bin/swift-frontend", arguments: [target.appendingPathComponent("Contents/Library/VoAssistSpeech/TTSService.swift").path]),
            InstallerProcess(pid: 9, parent: 0, uid: 501, executable: "/usr/bin/swift-frontend", arguments: ["/tmp/TTSService.swift"]),
        ]
        XCTAssertEqual(Set(InstallationRuntime.ownedProcesses(processes, app: target, uid: 501).map(\.pid)), [1, 2, 5, 8])
    }
    func testArgumentReaderPreservesSpaces() throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sh")
        child.arguments = ["-c", "read line", "path with spaces"]
        let input = Pipe(); child.standardInput = input
        try child.run()
        defer { child.terminate(); child.waitUntilExit() }
        XCTAssertTrue(InstallationRuntime.arguments(child.processIdentifier).contains("path with spaces"))
    }
    func testStopsOnlyIsolatedOwnedProcess() throws {
        // 独立临时进程，不访问真实 LaunchAgent，也不停止用户正在使用的语音。
        let service = payload.appendingPathComponent(AssistantInstallation.backgroundService)
        try FileManager.default.removeItem(at: service)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: service)
        let owned = Process(); owned.executableURL = service; owned.arguments = ["60"]
        let unrelated = Process(); unrelated.executableURL = URL(fileURLWithPath: "/bin/sleep"); unrelated.arguments = ["60"]
        try owned.run(); try unrelated.run()
        defer {
            if owned.isRunning { owned.terminate() }; owned.waitUntilExit()
            if unrelated.isRunning { unrelated.terminate() }; unrelated.waitUntilExit()
        }
        try InstallationRuntime.stop(app: payload, status: { _ in }, stopJob: {})
        owned.waitUntilExit()
        XCTAssertFalse(owned.isRunning)
        XCTAssertTrue(unrelated.isRunning)
    }
    func testDestinationRaceDoesNotOverwriteNewArrival() throws {
        XCTAssertThrowsError(try AssistantInstallation.install(payload: payload, applications: apps,
            verify: { _, _ in }, stop: { _ in try self.makeApp(self.target, version: "external") }, status: { _ in }))
        XCTAssertEqual(try version(target), "external")
    }
}
