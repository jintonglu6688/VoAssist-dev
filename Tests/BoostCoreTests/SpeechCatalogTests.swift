import XCTest
@testable import BoostCore

final class SpeechCatalogTests: XCTestCase {
    private let a = VoiceEntry(id: "com.apple.voice.a", name: "婷婷", lang: "zh-CN")
    private let b = VoiceEntry(id: "com.apple.voice.b", name: "声音1", lang: "zh-CN")
    private let c = VoiceEntry(id: "com.apple.voice.c", name: "声音1", lang: "zh-CN")
    func testEqualSizedListsKeepBothUniqueVoicesAndSameNameVariants() {
        let result = SpeechCatalog.select(native: [a, b], script: [b, c])
        XCTAssertEqual(Set(result.voices.map(\.id)), Set([a.id, b.id, c.id]))
        XCTAssertEqual(result.voices.count, 3)
        XCTAssertEqual(result.nativeIDs, Set([a.id, b.id]))
        XCTAssertEqual(result.scriptIDs, Set([b.id, c.id]))
    }
    func testLargerListDoesNotHideOtherListsUniqueVoice() {
        for (native, script) in [([a, b], [c]), ([a], [b, c])] {
            XCTAssertEqual(Set(SpeechCatalog.select(native: native, script: script).voices.map(\.id)), Set([a.id, b.id, c.id]))
        }
    }
    func testDuplicateIdentifierUsesPreferredMetadataAndFiltersExtensions() {
        let updated = VoiceEntry(id: b.id, name: "更新名称", lang: b.lang)
        let recursive = VoiceEntry(id: "com.zdyi.voassist.voice", name: "助手", lang: "zh-CN")
        let result = SpeechCatalog.select(native: [a, b], script: [updated, c, recursive], warning: "测试警告")
        XCTAssertEqual(result.voices.count, 3)
        XCTAssertEqual(result.voices.first { $0.id == b.id }?.name, updated.name)
        XCTAssertEqual(result.warning, "测试警告")
    }
}
