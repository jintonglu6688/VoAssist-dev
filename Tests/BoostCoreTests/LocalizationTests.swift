import XCTest
@testable import BoostCore

final class LocalizationTests: XCTestCase {
    private var resourceRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Mac/Localization")
    }
    private func bundle(_ language: String) throws -> Bundle {
        try XCTUnwrap(Bundle(url: resourceRoot.appendingPathComponent("\(language).lproj")))
    }
    private func table(_ language: String, _ name: String = "Localizable") throws -> [String: String] {
        let data = try Data(contentsOf: resourceRoot.appendingPathComponent("\(language).lproj/\(name).strings"))
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
    }
    func testBothLanguagesHaveMatchingKeysAndPlaceholders() throws {
        let chinese = try table("zh-Hans"), english = try table("en")
        XCTAssertEqual(Set(chinese.keys), Set(english.keys))
        let pattern = try NSRegularExpression(pattern: #"\{\d+\}"#)
        func placeholders(_ value: String) -> [String] {
            pattern.matches(in: value, range: NSRange(value.startIndex..., in: value))
                .map { (value as NSString).substring(with: $0.range) }.sorted()
        }
        for (key, translated) in english {
            XCTAssertFalse(translated.isEmpty, key)
            XCTAssertEqual(placeholders(key), placeholders(translated), key)
        }
    }
    func testDynamicNamesRemainVerbatimInBothLanguages() throws {
        let name = "我的方案 婷婷 Sakura {1} 100% \\ voice"
        XCTAssertEqual(L10n.text("语音方案，\(name)", bundle: try bundle("en")), "Voice scheme, \(name)")
        XCTAssertEqual(L10n.text("语音方案，\(name)", bundle: try bundle("zh-Hans")), "语音方案，\(name)")
        XCTAssertEqual(L10n.text("已导入 \(3) 条规则，跳过 \(2) 条重复规则。", bundle: try bundle("en")), "Rules imported: 3. Duplicate rules skipped: 2.")
        XCTAssertEqual(L10n.lookup("用户自定义方案", bundle: try bundle("en")), "用户自定义方案")
    }
    func testLocalizedAppMetadata() throws {
        let english = try table("en", "InfoPlist"), chinese = try table("zh-Hans", "InfoPlist")
        XCTAssertEqual(english["CFBundleDisplayName"], "VoAssist")
        XCTAssertEqual(chinese["CFBundleDisplayName"], "旁白助手")
        XCTAssertEqual(english["旁白助手方案"], "VoAssist Scheme")
    }
}
