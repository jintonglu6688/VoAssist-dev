import XCTest
@testable import BoostCore

final class VoiceDisplayNamesTests: XCTestCase {
    func testSiriVariantsHaveStableDistinctLabels() {
        let base = VoiceEntry(id: "com.apple.ttsbundle.gryphon_Li-Mu_zh-CN_premium", name: "声音1", lang: "zh-CN")
        let neural = VoiceEntry(id: "com.apple.ttsbundle.gryphon-neural_Li-Mu_zh-CN_premium", name: "声音1", lang: "zh-CN")
        let result = VoiceDisplayNames.labels(for: [base, neural])
        XCTAssertEqual(result[base.id], "声音1（gryphon）")
        XCTAssertEqual(result[neural.id], "声音1（gryphon-neural）")
        XCTAssertEqual(result, VoiceDisplayNames.labels(for: [neural, base]))
    }

    func testSameNameInDifferentLanguagesIsNotAConflict() {
        let chinese = VoiceEntry(id: "com.apple.a", name: "声音1", lang: "zh-CN")
        let english = VoiceEntry(id: "com.apple.b", name: "声音1", lang: "en-US")
        XCTAssertEqual(VoiceDisplayNames.labels(for: [chinese, english]), [chinese.id: "声音1", english.id: "声音1"])
    }

    func testCompactVariantsAndDuplicateIdentifiers() {
        let compact = VoiceEntry(id: "com.apple.voice.compact.zh-CN.Tingting", name: "Tingting", lang: "zh-CN")
        let small = VoiceEntry(id: "com.apple.voice.super-compact.zh-CN.Tingting", name: "Tingting", lang: "zh-CN")
        let result = VoiceDisplayNames.labels(for: [compact, compact, small])
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result[compact.id], "Tingting（compact）")
        XCTAssertEqual(result[small.id], "Tingting（super-compact）")
    }

    func testAmbiguousTokenizationFallsBackToFullIdentifier() {
        let a = VoiceEntry(id: "com.apple.a_b", name: "相同名称", lang: "en-US")
        let b = VoiceEntry(id: "com.apple.a.b", name: "相同名称", lang: "en-US")
        let result = VoiceDisplayNames.labels(for: [a, b])
        XCTAssertEqual(result[a.id], "相同名称（com.apple.a_b）")
        XCTAssertEqual(result[b.id], "相同名称（com.apple.a.b）")
    }
}
