import XCTest
@testable import BoostCore

#if os(macOS)
final class SchemeCompatibilityTests: XCTestCase {
    private let japanese = VoiceEntry(id: "com.apple.voice.compact.ja-JP.Kyoko", name: "Kyoko", lang: "ja-JP")
    private var triple: VoiceScheme {
        var s = VoiceScheme(name: "兼容性检查", main: .tingting, secondary: .samantha, third: japanese)
        s.boost = 2
        s.secondaryBoost = 1.3
        s.thirdBoost = 1.7
        s.secondaryRate = 0.8
        s.thirdRate = 1.2
        s.secondaryGainDB = -3
        s.thirdGainDB = 4
        s.useRules = false
        s.numbers = .digits
        return s
    }

    private func withStore(_ body: () throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        SharedStore.testContainer = folder
        defer { SharedStore.testContainer = nil; try? FileManager.default.removeItem(at: folder) }
        try body()
    }

    func testSavingIndependentOptionalVoicesAndRejectingDuplicates() throws {
        try withStore {
            XCTAssertTrue(VoiceScheme.save([]))
            for (index, pair) in [(nil, nil), (VoiceEntry.samantha, nil), (nil, japanese), (VoiceEntry.samantha, japanese)].enumerated() {
                let scheme = VoiceScheme(name: "组合 \(index)", main: .tingting, secondary: pair.0, third: pair.1)
                _ = try VoiceScheme.store(scheme)
                XCTAssertEqual(VoiceScheme.load().last, scheme)
            }
            let saved = VoiceScheme.load()
            for main in [VoiceEntry(id: "", name: "", lang: ""), VoiceEntry(id: VoiceEntry.tingting.id, name: "", lang: " ")] {
                let invalid = VoiceScheme(name: "缺少主语音", main: main, secondary: nil)
                XCTAssertThrowsError(try VoiceScheme.store(invalid)) { error in
                    XCTAssertEqual(error as? VoiceScheme.EditError, .missingMainVoice)
                }
                XCTAssertEqual(VoiceScheme.load(), saved)
            }
            var invalid = triple
            invalid.third = .samantha
            XCTAssertEqual(invalid.duplicateVoiceRoles, [.third])
            XCTAssertThrowsError(try VoiceScheme.store(invalid))
            XCTAssertEqual(VoiceScheme.load(), saved)
        }
    }

    func testCheckingConflictDoesNotModifySavedSchemeOrLiveAudition() throws {
        try withStore {
            let original = triple
            XCTAssertTrue(VoiceScheme.save([original]))
            let owner = UUID()
            XCTAssertTrue(SchemeAudition.publish(original, owner: owner))
            XCTAssertEqual(original.mainVoiceConflicts(with: japanese), [.third])
            XCTAssertEqual(VoiceScheme.load(), [original])
            XCTAssertEqual(SchemeAudition.active(for: original), original)
            SchemeAudition.end(owner: owner)
            XCTAssertEqual(SchemeAudition.active(for: original), original)
        }
    }

    func testConfirmedMainChangeClearsOnlyConflictsAndPreservesSettings() {
        let original = triple
        let changed = original.replacingMain(with: japanese)
        XCTAssertEqual(changed.main, japanese)
        XCTAssertNil(changed.third)
        XCTAssertEqual(changed.secondary, original.secondary)
        XCTAssertEqual(changed.id, original.id)
        XCTAssertEqual(changed.providerIdentifier, original.providerIdentifier)
        XCTAssertEqual(changed.name, original.name)
        XCTAssertEqual(changed.boost, original.boost)
        XCTAssertEqual(changed.secondaryBoost, original.secondaryBoost)
        XCTAssertEqual(changed.thirdBoost, original.thirdBoost)
        XCTAssertEqual(changed.secondaryRate, original.secondaryRate)
        XCTAssertEqual(changed.thirdRate, original.thirdRate)
        XCTAssertEqual(changed.useRules, original.useRules)
        XCTAssertEqual(changed.numbers, original.numbers)
        XCTAssertEqual(changed.balanceVolume, original.balanceVolume)
        XCTAssertNil(changed.secondaryGainDB)
        XCTAssertNil(changed.thirdGainDB)
        XCTAssertFalse(changed.hasDuplicateLanguages)
        XCTAssertEqual(original.replacingMain(with: original.main), original)
    }

    func testChineseVariantsAndEnglishRegionsAreDetectedAsConflicts() {
        let cantonese = VoiceEntry(id: "yue", name: "粤语", lang: "yue-HK")
        let traditional = VoiceEntry(id: "zh", name: "繁体中文", lang: "zh-TW")
        let invalid = VoiceScheme(name: "历史重复配置", main: .samantha, secondary: cantonese, third: traditional)
        XCTAssertEqual(invalid.mainVoiceConflicts(with: .tingting), [.other, .third])
        let changed = invalid.replacingMain(with: .tingting)
        XCTAssertNil(changed.secondary)
        XCTAssertNil(changed.third)
        let british = VoiceEntry(id: "en", name: "英国英语", lang: "en-GB")
        XCTAssertEqual(triple.mainVoiceConflicts(with: british), [.other])
    }

    func testSaveAfterBackgroundCalibrationDoesNotRestoreObsoleteGains() throws {
        try withStore {
            var original = triple
            original.secondaryGainDB = nil
            original.thirdGainDB = nil
            XCTAssertTrue(VoiceScheme.save([original]))
            var measured = original
            measured.secondaryGainDB = -2
            measured.thirdGainDB = 3
            _ = try VoiceScheme.store(measured, replacing: original)
            let changed = original.replacingMain(with: japanese)
            let saved = try VoiceScheme.store(changed, replacing: original)
            XCTAssertEqual(saved, [changed])
            XCTAssertNil(saved[0].secondaryGainDB)
            XCTAssertNil(saved[0].thirdGainDB)
            XCTAssertThrowsError(try VoiceScheme.store(original, replacing: original))
            XCTAssertEqual(VoiceScheme.load(), saved)
        }
    }

    func testSameLanguageMainChangeCanBeAuditionedAndCancelled() throws {
        try withStore {
            let original = triple
            XCTAssertTrue(VoiceScheme.save([original]))
            let replacement = VoiceEntry(id: "com.apple.voice.compact.zh-CN.Test", name: "另一个主声音", lang: "zh-CN")
            let changed = original.replacingMain(with: replacement)
            XCTAssertEqual(changed.secondary, original.secondary)
            XCTAssertEqual(changed.third, original.third)
            let owner = UUID()
            XCTAssertTrue(SchemeAudition.publish(changed, owner: owner))
            XCTAssertEqual(SchemeAudition.active(for: original), changed)
            XCTAssertEqual(VoiceScheme.load(), [original])
            SchemeAudition.end(owner: owner)
            XCTAssertEqual(SchemeAudition.active(for: original), original)
            let changedLanguage = original.replacingMain(with: japanese)
            XCTAssertTrue(SchemeAudition.publish(changedLanguage, owner: owner))
            XCTAssertEqual(SchemeAudition.active(for: original), original, "改变方案语言后不能继续实时试用")
        }
    }

    func testThirdVoiceImportExportPreservesReadingOptionsAndRemapsIDs() throws {
        try withStore {
            XCTAssertTrue(VoiceScheme.save([]))
            XCTAssertTrue(RuleBook.save([]))
            let original = triple
            let rule = ReadingRule(find: "temp", replace: "临时", ignoreCase: true, wholeWord: true)
            let exported = ShareBundle(schemes: [original], rules: [rule]).portableText()
            let bundle = try XCTUnwrap(ShareBundle.parse(exported))
            XCTAssertEqual(bundle.schemes?.first?.third?.id, japanese.id.replacingOccurrences(of: ".compact.", with: ".super-compact."))
            let result = try bundle.importOnMac(voices: [.tingting, .samantha, japanese])
            let imported = try XCTUnwrap(result.merged.schemes.first)
            XCTAssertEqual(imported.third, japanese)
            XCTAssertEqual(imported.secondary, original.secondary)
            XCTAssertEqual(imported.thirdBoost, original.thirdBoost)
            XCTAssertEqual(imported.thirdRate, original.thirdRate)
            XCTAssertEqual(imported.useRules, original.useRules)
            XCTAssertEqual(imported.numbers, original.numbers)
            XCTAssertEqual(imported.balanceVolume, original.balanceVolume)
            XCTAssertNil(imported.secondaryGainDB)
            XCTAssertNil(imported.thirdGainDB)
            XCTAssertNotEqual(imported.id, original.id)
            XCTAssertTrue(result.missing.isEmpty)
            XCTAssertEqual(RuleBook(RuleBook.loadRules()).apply("TEMP tempFile"), "临时 tempFile")
        }
    }

    func testRuleSwitchesAndNumberReadingRunBeforeLanguageAssignment() {
        var s = triple
        s.useRules = true
        let rules = RuleBook([
            ReadingRule(find: "temp", replace: "Hello", ignoreCase: true, wholeWord: true),
            ReadingRule(find: "tempFile", replace: "错误", enabled: false),
            ReadingRule(find: "占位", replace: "こんにちは"),
            ReadingRule(find: #"\b(12)\b"#, replace: "$1.5", regex: true)
        ])
        let detect: (LanguageRuns.TextPart) -> String? = { $0.kind == .latin ? "en" : $0.text.contains("こんにちは") ? "ja" : "zh" }
        let input = "TEMP tempFile 占位 12"
        let on = s.runs(input, rules: rules, detect: detect)
        XCTAssertEqual(on.map(\.text).joined(), "Hello tempFile こんにちは 一二点五")
        XCTAssertTrue(on.contains { $0.voice == .third && $0.text.contains("こんにちは") })
        XCTAssertTrue(on.contains { $0.voice == .main && $0.text.contains("一二点五") })
        s.useRules = false
        let off = s.runs(input, rules: rules, detect: detect)
        XCTAssertEqual(off.map(\.text).joined(), "TEMP tempFile 占位 一二")
        XCTAssertFalse(off.contains { $0.voice == .third })
        s.numbers = .system
        XCTAssertEqual(s.runs(input, rules: rules, detect: detect).map(\.text).joined(), input)
    }

    func testThirdSpeedAndBalanceSwitchesRemainIndependent() throws {
        try withStore {
            let original = triple
            XCTAssertTrue(VoiceScheme.save([original]))
            XCTAssertTrue(VoiceScheme.saveBoost(3, for: original.id, voice: .main))
            XCTAssertTrue(VoiceScheme.saveBoost(1.9, for: original.id, voice: .third))
            let saved = try XCTUnwrap(VoiceScheme.load().first)
            XCTAssertEqual(saved.boost(for: .main), 3)
            XCTAssertEqual(saved.boost(for: .other), 1.3)
            XCTAssertEqual(saved.boost(for: .third), 1.9)
            XCTAssertEqual(saved.useRules, original.useRules)
            XCTAssertEqual(saved.numbers, original.numbers)
            var off = saved
            off.balanceVolume = false
            XCTAssertEqual(off.gain(for: .other), 1)
            XCTAssertEqual(off.gain(for: .third), 1)
            XCTAssertEqual(saved.gain(for: .third), Float(pow(10, 4.0 / 20)), accuracy: 0.0001)
            let plan = ApplePlanner.plan("<speak><prosody rate=\"200%\">Hello こんにちは</prosody></speak>", scheme: saved,
                rules: RuleBook([]), map: .measured) { $0.kind == .latin ? "en" : "ja" }
            XCTAssertEqual(plan.pieces.map(\.speed), [1.6, 2.4])
        }
    }

    func testSentenceSwitchDoesNotTurnFilenameDotIntoPause() {
        for cut in [PieceCut.none, .sentence, .clause] {
            let plan = ApplePlanner.plan("<speak>打开新的文件夹。你好.3gp，Hello</speak>", scheme: triple,
                rules: RuleBook([]), map: .measured, cutAt: cut) { $0.kind == .latin ? "en" : "zh" }
            guard let dot = plan.pieces.firstIndex(where: { $0.text == "." }) else { return XCTFail("文件名分隔点应独立读取") }
            XCTAssertEqual(plan.pieces[dot].voice, .main)
            XCTAssertEqual(plan.pieceCapMs[dot], 0)
            XCTAssertTrue(plan.pieces.contains { $0.voice == .other && $0.text.contains("gp") })
        }
    }

    func testCalibrationUsesVoiceLanguageAndSettingsUpdatesPreserveOtherSwitches() throws {
        let backend = SpeechBackendTests.FakeBackend()
        SystemVoice.configureBackend { backend }
        defer { SystemVoice.configureBackend(nil) }
        XCTAssertNotNil(Loudness.measure(voice: SystemVoice(), entry: japanese))
        XCTAssertEqual(backend.requests.first?.text, VoiceSamples.calibrationText(for: "ja-JP"))
        XCTAssertTrue(backend.requests.first?.text?.contains("今日は") == true)
        try withStore {
            var settings = BoostSettings()
            settings.allAtOnce = true
            settings.cutAt = .clause
            settings.logSpeech = true
            settings.logUntil = Date().addingTimeInterval(1000)
            XCTAssertTrue(BoostSettings.save(settings))
            XCTAssertTrue(BoostSettings.update { $0.rateMap = .measured })
            let saved = BoostSettings.load()
            XCTAssertTrue(saved.allAtOnce)
            XCTAssertEqual(saved.cutAt, .clause)
            XCTAssertTrue(saved.logSpeech)
            XCTAssertEqual(saved.logUntil, settings.logUntil)
        }
    }
}
#endif
