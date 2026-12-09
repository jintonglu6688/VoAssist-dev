import XCTest
@testable import BoostCore

final class SpeechBackendTests: XCTestCase {
    final class FakeBackend: SpeechBackend {
        var requests: [SpeechBackendRequest] = []
        var missing = Set<String>()
        func resolve(_ entry: VoiceEntry) throws -> ResolvedSpeechVoice {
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
