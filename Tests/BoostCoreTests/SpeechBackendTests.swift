import XCTest
@testable import BoostCore

final class SpeechBackendTests: XCTestCase {
    final class FakeBackend: SpeechBackend {
        var requests: [SpeechBackendRequest] = []
        var missing = Set<String>()
        var resolved: [String] = []
        func resolve(_ entry: VoiceEntry) throws -> ResolvedSpeechVoice {
            resolved.append(entry.id)
            if missing.contains(entry.id) { throw SpeechBackendError("所选声音不存在") }
            return ResolvedSpeechVoice(entry: entry)
        }
        func speak(_ request: SpeechBackendRequest, isCancelled: () -> Bool,
                   onPCM: ([Float], Int) -> Void) throws -> SystemVoice.Outcome {
            if isCancelled() { return .cancelled }
            requests.append(request)
            onPCM(Array(repeating: 0.25, count: 512), 0)
            onPCM([], 1)
            return .done
        }
        func wake() {}
    }
    override func tearDown() { SystemVoice.configureBackend(nil); super.tearDown() }

    func testOpaqueVoiceDoesNotRequireNativeObjectAndPreservesParameters() throws {
        let backend = FakeBackend()
        SystemVoice.configureBackend { backend }
        let voice = SystemVoice()
        let entry = VoiceEntry(id: "opaque-script-voice", name: "测试声音", lang: "zh-CN")
        let resolved = try XCTUnwrap(voice.resolve(entry))
        XCTAssertNil(resolved.native)
        var pcm: [Float] = []
        XCTAssertEqual(voice.speak("测试", voice: resolved, rate: 0.7, pitch: 1.2, isCancelled: { false }) { pcm += $0 }, .done)
        XCTAssertEqual(pcm.count, 512)
        XCTAssertEqual(backend.requests.first?.voice, entry)
        XCTAssertEqual(backend.requests.first?.rate, 0.7)
        XCTAssertEqual(backend.requests.first?.pitch, 1.2)
        XCTAssertTrue(voice.loadedVoices.contains(entry.id))
        XCTAssertFalse(voice.isBusy)
    }
    func testMissingSecondaryIsReportedInsteadOfSilentlyRemoved() {
        let backend = FakeBackend()
        backend.missing.insert("missing")
        SystemVoice.configureBackend { backend }
        let scheme = VoiceScheme(name: "双语", main: VoiceEntry(id: "main", name: "主声音", lang: "zh-CN"),
                                 secondary: VoiceEntry(id: "missing", name: "副声音", lang: "en-US"))
        let main = SystemVoice(), other = SystemVoice()
        let result = BoostSynthesis.runPieces(ssml: "<speak>你好 world</speak>", scheme: scheme, settings: BoostSettings(),
                                             rules: RuleBook([]), main: main, other: other, isCancelled: { false }) { _ in XCTFail("不能返回替代声音") }
        XCTAssertEqual(result, .noVoice)
        XCTAssertTrue(backend.requests.isEmpty)
        XCTAssertEqual(other.lastError, "所选声音不存在")
    }
    func testUnusedMissingSecondaryDoesNotPreventChineseInAnyPipeline() {
        checkSecondaryUsage(text: "打开设置", expectsSecondary: false)
    }
    func testUsedMissingSecondaryFailsBeforeAudioInAnyPipeline() {
        checkSecondaryUsage(text: "打开 Settings", expectsSecondary: true)
    }
    func testRulesRemovingEnglishDoNotRequireMissingSecondary() {
        checkSecondaryUsage(text: "打开 Settings", rules: RuleBook([ReadingRule(find: "Settings", replace: "设置")]), expectsSecondary: false)
    }
    func testRulesIntroducingEnglishRequireSecondary() {
        checkSecondaryUsage(text: "打开设置", rules: RuleBook([ReadingRule(find: "设置", replace: "Settings")]), expectsSecondary: true)
    }
    private func checkSecondaryUsage(text: String, rules: RuleBook = RuleBook([]), expectsSecondary: Bool,
                                     file: StaticString = #filePath, line: UInt = #line) {
        for pipeline in 0..<3 {
            let backend = FakeBackend()
            backend.missing.insert("missing")
            SystemVoice.configureBackend { backend }
            let scheme = VoiceScheme(name: "双语", main: VoiceEntry(id: "main", name: "主声音", lang: "zh-CN"),
                                     secondary: VoiceEntry(id: "missing", name: "副声音", lang: "en-US"))
            let main = SystemVoice(), other = SystemVoice()
            var samples: [Float] = []
            let result: BoostSynthesis.Status
            let ssml = "<speak>\(text)</speak>"
            switch pipeline {
            case 0:
                result = BoostSynthesis.run(ssml: ssml, scheme: scheme, settings: BoostSettings(), rules: rules,
                                            voice: main, isCancelled: { false }) { samples += $0 }
            case 1:
                result = BoostSynthesis.runPieces(ssml: ssml, scheme: scheme, settings: BoostSettings(), rules: rules,
                                                  main: main, other: other, isCancelled: { false }) { samples += $0 }
            default:
                result = BoostSynthesis.runPerVoice(ssml: ssml, scheme: scheme, settings: BoostSettings(), rules: rules,
                                                    main: main, other: other, isCancelled: { false }) { samples += $0 }
            }
            XCTAssertEqual(backend.resolved.contains("missing"), expectsSecondary, "pipeline \(pipeline)", file: file, line: line)
            XCTAssertEqual(result, expectsSecondary ? .noVoice : .ok, file: file, line: line)
            if expectsSecondary {
                XCTAssertTrue(samples.isEmpty, file: file, line: line)
                XCTAssertTrue(backend.requests.isEmpty, file: file, line: line)
            } else {
                XCTAssertTrue(samples.contains { abs($0) > 0.001 }, file: file, line: line)
                XCTAssertFalse(backend.requests.isEmpty, file: file, line: line)
            }
        }
    }
    func testTransitionSettingChangesSynthesizedAudioWithoutRestart() {
        let backend = FakeBackend()
        SystemVoice.configureBackend { backend }
        let main = SystemVoice(), other = SystemVoice()
        let scheme = VoiceScheme(name: "衔接测试", main: .tingting, secondary: .samantha)
        func render(_ ms: Int) -> Int {
            var scheme = scheme
            scheme.switchPauseMs = ms
            var count = 0
            let result = BoostSynthesis.runPieces(ssml: "<speak>你好ABC</speak>", scheme: scheme,
                settings: BoostSettings(), rules: RuleBook([]), main: main, other: other,
                isCancelled: { false }) { count += $0.count }
            XCTAssertEqual(result, .ok)
            return count
        }
        let baseline = render(0)
        XCTAssertEqual(render(100) - baseline, SystemVoice.sampleRate / 10)
        XCTAssertEqual(render(0), baseline)
    }

    func testFixedTransitionSurvivesVoiceOverRateAndIndependentSpeeds() {
        let backend = FakeBackend()
        SystemVoice.configureBackend { backend }
        let main = SystemVoice(), other = SystemVoice()
        for rate in [50.0, 70, 100] {
            for boost in [0.5, 1, 1.5, 3, 6] {
                var scheme = VoiceScheme(name: "固定衔接", main: .tingting, secondary: .samantha)
                scheme.boost = boost
                scheme.secondaryBoost = 0.8
                func render(_ ms: Int) -> Int {
                    scheme.switchPauseMs = ms
                    var count = 0
                    let result = BoostSynthesis.runPieces(ssml: VoiceOverRate.previewSSML("你好ABC", percent: rate),
                        scheme: scheme, settings: BoostSettings(), rules: RuleBook([]), main: main, other: other,
                        isCancelled: { false }) { count += $0.count }
                    XCTAssertEqual(result, .ok)
                    return count
                }
                // 0 ms 仍保留自然余韵和变速器尾部；对比两个高于尾部长度的目标值。
                XCTAssertEqual(render(100) - render(30), SystemVoice.sampleRate / 10 - SystemVoice.sampleRate * 30 / 1000,
                               "VO=\(rate), boost=\(boost)")
            }
        }
    }

    func testCancelledRequestProducesNoAudio() throws {
        let backend = FakeBackend()
        SystemVoice.configureBackend { backend }
        let voice = SystemVoice()
        let resolved = try XCTUnwrap(voice.resolve(VoiceEntry(id: "test", name: "测试", lang: "zh-CN")))
        XCTAssertEqual(voice.speak("测试", voice: resolved, rate: 0.5, pitch: 1, isCancelled: { true }) { _ in XCTFail("取消后不应有音频") }, .cancelled)
        XCTAssertTrue(backend.requests.isEmpty)
        XCTAssertFalse(voice.isBusy)
    }
}
