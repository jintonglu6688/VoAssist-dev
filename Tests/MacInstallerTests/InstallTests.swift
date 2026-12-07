import XCTest

final class InstallTests: XCTestCase {
    func testInstallPreservesExistingBundleAndRejectsBrokenPayload() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? files.removeItem(at: root) }
        let app = root.appendingPathComponent("VoAssistMac.app", isDirectory: true)
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        try files.createDirectory(at: contents, withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": "com.zdyi.voassist.mac", "CFBundlePackageType": "APPL"]
        try PropertyListEncoder().encode(info).write(to: contents.appendingPathComponent("Info.plist"))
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
        let marker = installed.appendingPathComponent("existing")
        try Data([42]).write(to: marker)
        XCTAssertThrowsError(try installAssistant(archive, in: applications)) { error in
            XCTAssertEqual((error as NSError).code, NSFileWriteFileExistsError)
        }
        XCTAssertEqual(try Data(contentsOf: marker), Data([42]))

        try files.removeItem(at: installed)
        try Data("invalid".utf8).write(to: archive)
        XCTAssertThrowsError(try installAssistant(archive, in: applications))
        XCTAssertFalse(files.fileExists(atPath: installed.path))
    }
}
