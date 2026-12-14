import XCTest
@testable import BoostCore

final class LanguageRoutingTests: XCTestCase {
    let japanese = VoiceEntry(id: "com.apple.voice.compact.ja-JP.Kyoko", name: "Kyoko", lang: "ja-JP")
    let korean = VoiceEntry(id: "com.apple.voice.compact.ko-KR.Yuna", name: "Yuna", lang: "ko-KR")
    var scheme: VoiceScheme { VoiceScheme(name: "三语", main: .tingting, secondary: .samantha, third: japanese) }

    func testQuotedSpeechHasIndependentDetectionAndPairedPunctuation() {
        let cases = [
            ("小明说：“今日はいい天気ですね。”", ["小明说", "今日はいい天気ですね"], [LanguageRun("小明说：", .main), LanguageRun("“今日はいい天気ですね。”", .third)]),
            ("他说：“Hello world!”然后离开了。", ["他说", "Hello world", "然后离开了"], [LanguageRun("他说：", .main), LanguageRun("“Hello world!”", .other), LanguageRun("然后离开了。", .main)]),
            ("他说：\"I'm here, don't go!\"然后离开了。", ["他说", "I'm here", "don't go", "然后离开了"], [LanguageRun("他说：", .main), LanguageRun("\"I'm here, don't go!\"", .other), LanguageRun("然后离开了。", .main)]),
            ("中文「『今日は晴れです？！』」中文", ["中文", "今日は晴れです", "中文"], [LanguageRun("中文", .main), LanguageRun("「『今日は晴れです？！』」", .third), LanguageRun("中文", .main)]),
            ("中文，今日は晴れです。中文", ["中文", "今日は晴れです", "中文"], [LanguageRun("中文，", .main), LanguageRun("今日は晴れです。", .third), LanguageRun("中文", .main)])
        ]
        for (text, expectedInputs, expectedRuns) in cases {
            var inputs: [String] = []
            let runs = LanguageRuns.split(text, scheme: scheme) { part in
                inputs.append(part.text)
                return part.kind == .latin ? "en" : part.text.contains("今日") ? "ja" : "zh"
            }
            XCTAssertEqual(inputs, expectedInputs, text)
            XCTAssertEqual(runs, expectedRuns, text)
            XCTAssertEqual(runs.map(\.text).joined(), text)
        }
    }

    func testSpacedKanaInWindowTitleDoesNotChangeNearbyChinese() {
        for title in ["哔哩哔哩 (゜-゜)つロ 干杯~-bilibili（当前）",
                      "哔哩哔哩   左括号   ゜-゜  右括号   つロ 干杯  波浪号   -bilibili"] {
            let runs = LanguageRuns.split(title, scheme: scheme)
            XCTAssertEqual(runs.map(\.text).joined(), title)
            XCTAssertEqual(runs.filter { $0.voice == .third }.map(\.text), ["つロ "])
            XCTAssertEqual(runs.filter { $0.voice == .other }.map(\.text), ["bilibili"])
            let plan = ApplePlanner.plan("<speak>\(title)</speak>", scheme: scheme, rules: RuleBook([]), map: .measured)
            XCTAssertEqual(plan.pieces.filter { $0.voice == .third }.map(\.text), ["つロ "])
            XCTAssertTrue(plan.pieces.contains { $0.voice == .main && $0.text.contains("干杯") })
        }
        for text in ["東京に行きます", "東京、こんにちは", "東京 今日は晴れです"] {
            var inputs: [String] = []
            _ = LanguageRuns.split(text, scheme: scheme) { inputs.append($0.text); return "ja" }
            XCTAssertEqual(inputs, [text])
        }
    }

    func testVoiceOverBracketedReviewTitleKeepsChineseBeforeProductName() {
        let title = "【送测】高性价比新选择？Fosi SP400无源音箱开箱  加号   评测"
        let ssml = #"<speak><prosody pitch="+0.0%" rate="219.99998%" volume="+0.0dB"><lang xml:lang="cmn"><voice name=""><break time="60.0ms"/>\#(title)</voice><voice name=""><break time="60.0ms"/>链接</voice><voice name=""><break time="60.0ms"/>标题级别3</voice></lang></prosody></speak>"#
        let plan = ApplePlanner.plan(ssml, scheme: scheme, rules: RuleBook([]), map: .measured)
        XCTAssertEqual(plan.segments, [.main, .other, .main])
        XCTAssertEqual(plan.pieces.filter { $0.voice == .other }.map(\.text), ["Fosi SP"])
        XCTAssertEqual(plan.pieces.map(\.text).joined(), title + "链接标题级别3")
    }

    func testVoiceOverExpandedEmojiWithLeadingSpaceKeepsMainVoice() {
        let prefix = " 派对礼宾花  "
        let english = "Update ran successfully! Please restart Codex.\n"
        let text = prefix + english
        XCTAssertEqual(LanguageRuns.split(text, scheme: scheme), [LanguageRun(prefix, .main), LanguageRun(english, .other)])
        let ssml = #"<speak><prosody pitch="+0.0%" rate="219.99998%" volume="+0.0dB"><lang xml:lang="cmn"><voice name="">\#(text)</voice></lang></prosody></speak>"#
        let plan = ApplePlanner.plan(ssml, scheme: scheme, rules: RuleBook([]), map: .measured)
        XCTAssertEqual(plan.segments, [.main, .other])
        XCTAssertEqual(plan.pieces.first?.text, prefix)
        XCTAssertEqual(LanguageRuns.split("（中文） Hello", scheme: scheme),
                       [LanguageRun("（中文） ", .main), LanguageRun("Hello", .other)])
        XCTAssertEqual(LanguageRuns.split("  Hello", scheme: scheme), [LanguageRun("  Hello", .other)])
    }

    func testCelebrationEmojiKeepsMainVoiceBeforeEnglishAnnouncement() {
        let text = "🎉 Update ran successfully! Please restart Codex."
        let expected = [LanguageRun("🎉 ", .main), LanguageRun("Update ran successfully! Please restart Codex.", .other)]
        XCTAssertEqual(LanguageRuns.split(text, scheme: scheme), expected)
        XCTAssertEqual(scheme.runs(text, rules: RuleBook([])), expected)
        XCTAssertEqual(LanguageRuns.split("🎉", scheme: scheme), [LanguageRun("🎉", .main)])
        for ssml in ["<speak>\(text)</speak>", "<speak><lang xml:lang=\"en-US\"><voice name=\"\">\(text)</voice></lang></speak>"] {
            let plan = ApplePlanner.plan(ssml, scheme: scheme, rules: RuleBook([]), map: .measured)
            XCTAssertEqual(plan.pieces.first?.text, "🎉 ")
            XCTAssertEqual(plan.pieces.first?.voice, .main)
            XCTAssertTrue(plan.pieces.dropFirst().allSatisfy { $0.voice == .other })
        }
    }

    func testChineseThresholdIsAppliedPerSchemeAcrossPlanningPaths() throws {
        var custom = scheme
        for (percent, expected): (Int, RunVoice) in [(20, .main), (40, .third), (50, .third), (0, .main)] {
            custom.chineseThresholdPercent = percent
            XCTAssertEqual(custom.runs("星号", rules: RuleBook([])), [LanguageRun("星号", expected)])
            let plan = ApplePlanner.plan("<speak>星号</speak>", scheme: custom, rules: RuleBook([]), map: .measured)
            XCTAssertEqual(plan.segments, [expected])
            XCTAssertEqual(LanguageRuns.split("送る", scheme: custom), [LanguageRun("送る", .third)])
        }
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(custom)) as? [String: Any])
        for (value, expected): (Any?, Int) in [(nil, 20), ("bad", 20), (-1, 0), (51, 50)] {
            json["chineseThresholdPercent"] = value
            let restored = try JSONDecoder().decode(VoiceScheme.self, from: JSONSerialization.data(withJSONObject: json))
            XCTAssertEqual(restored.chineseThresholdPercent, expected)
        }
    }

    func testHanPreferenceRequiresChineseInTopTwoAboveTwentyPercent() {
        let candidates = ["ja": 0.79, "zh-Hans": 0.11, "zh-Hant": 0.10]
        XCTAssertEqual(LanguageRuns.dominantLanguageGroup(candidates, text: "号"), "zh")
        XCTAssertEqual(LanguageRuns.dominantLanguageGroup(candidates, text: "送る"), "ja")
        XCTAssertEqual(LanguageRuns.dominantLanguageGroup(candidates, text: "送A"), "ja")
        XCTAssertEqual(LanguageRuns.dominantLanguageGroup(["ja": 0.80, "zh": 0.20], text: "号"), "ja")
        XCTAssertEqual(LanguageRuns.dominantLanguageGroup(["ja": 0.81, "zh": 0.19], text: "号"), "ja")
        XCTAssertEqual(LanguageRuns.dominantLanguageGroup(["ja": 0.50, "ko": 0.29, "zh": 0.21], text: "号"), "ja")
        XCTAssertEqual(LanguageRuns.dominantLanguageGroup(["ko": 0.54, "zh": 0.46], text: "送"), "ko")
    }

    func testAmbiguousHanWordsAndVoiceOverPromptUseChinese() {
        let session = LanguageRuns.DetectionSession()
        for text in ["号", "星号", "星号 星号", "送", "波浪号", "歌曲名称"] {
            let part = LanguageRuns.TextPart(text: text, kind: .nonLatin)
            XCTAssertEqual(LanguageRuns.detectedLanguage(part), "zh", text)
            XCTAssertEqual(session.detect(part), "zh", text)
            XCTAssertEqual(LanguageRuns.split(text, scheme: scheme), [LanguageRun(text, .main)])
        }
        for text in ["0331:  波浪号   $ ", "1029   波浪号    % "] {
            XCTAssertEqual(LanguageRuns.split(text, scheme: scheme), [LanguageRun(text, .main)])
        }
        XCTAssertEqual(LanguageRuns.split("送る", scheme: scheme), [LanguageRun("送る", .third)])
    }

    func testDetectionCombinesProbabilitiesBeforeChoosingLanguageGroup() {
        XCTAssertEqual(LanguageRuns.dominantLanguageGroup(["ja": 0.365, "zh-Hant": 0.352, "zh-Hans": 0.283]), "zh")
        XCTAssertEqual(LanguageRuns.dominantLanguageGroup(["ja": 0.424, "zh-Hant": 0.323, "zh-Hans": 0.253]), "zh")
        XCTAssertEqual(LanguageRuns.dominantLanguageGroup(["ja": 0.7, "zh-Hant": 0.2, "zh-Hans": 0.1]), "ja")
        XCTAssertEqual(LanguageRuns.dominantLanguageGroup(["en": 0.4, "cmn": 0.25, "yue-HK": 0.2, "zh-Hant": 0.15]), "zh")
        XCTAssertNil(LanguageRuns.dominantLanguageGroup([:]))
    }

    func testReportedChineseLabelsUseChineseVoiceInAnyRole() {
        let chineseSecondary = VoiceScheme(name: "日中英", main: japanese, secondary: .tingting, third: .samantha)
        let chineseThird = VoiceScheme(name: "英日中", main: .samantha, secondary: japanese, third: .tingting)
        let session = LanguageRuns.DetectionSession()
        for text in ["歌手", "歌曲", "歌手：", "歌曲："] {
            let part = LanguageRuns.TextPart(text: text, kind: .nonLatin)
            XCTAssertEqual(LanguageRuns.detectedLanguage(part), "zh", text)
            XCTAssertEqual(session.detect(part), "zh", text)
            XCTAssertEqual(LanguageRuns.split(text, scheme: scheme), [LanguageRun(text, .main)])
            XCTAssertEqual(LanguageRuns.split(text, scheme: chineseSecondary), [LanguageRun(text, .other)])
            XCTAssertEqual(LanguageRuns.split(text, scheme: chineseThird), [LanguageRun(text, .third)])
            let plan = ApplePlanner.plan("<speak>\(text)</speak>", scheme: scheme, rules: RuleBook([]), map: .measured)
            XCTAssertTrue(plan.pieces.contains { $0.text.contains(text.trimmingCharacters(in: .punctuationCharacters)) })
            XCTAssertTrue(plan.pieces.allSatisfy { $0.voice == .main }, text)
        }
    }

    func testJapaneseStillUsesWholeContextAndCanRecognizeKanjiOnlyText() {
        for text in ["歌手と歌曲", "日本語の歌手", "東京", "音楽"] {
            XCTAssertEqual(LanguageRuns.detectedLanguage(.init(text: text, kind: .nonLatin)), "ja", text)
            XCTAssertEqual(LanguageRuns.split(text, scheme: scheme), [LanguageRun(text, .third)])
        }
    }

    func testPartsPreserveTextAndDoNotSplitJapaneseKanji() {
        let text = "打开 don't Wi-Fi、今日は晴れです，MP3 @設定"
        let parts = LanguageRuns.textParts(text)
        XCTAssertEqual(parts.map(\.text).joined(), text)
        XCTAssertTrue(parts.contains { $0.text == "don't Wi-Fi" && $0.kind == .latin })
        XCTAssertTrue(parts.contains { $0.text == "今日は晴れです" && $0.kind == .nonLatin })
        XCTAssertTrue(parts.contains { $0.text == "3" && $0.kind == .number })
    }

    func testRealDetectionAndThreeVoiceMatching() {
        let runs = LanguageRuns.split("打开设置，Hello、今日は晴れです。", scheme: scheme)
        XCTAssertEqual(runs, [LanguageRun("打开设置，", .main), LanguageRun("Hello、", .other), LanguageRun("今日は晴れです。", .third)])
    }

    func testNoChineseRequiredAndUnconfiguredLanguageFallsBack() {
        let s = VoiceScheme(name: "英日韩", main: .samantha, secondary: japanese, third: korean)
        XCTAssertFalse(s.hasDuplicateLanguages)
        let text = "Hello こんにちは world 안녕하세요 today 中文"
        let runs = LanguageRuns.split(text, scheme: s) { part in
            switch part.text.trimmingCharacters(in: .whitespacesAndNewlines) { case "こんにちは": return "ja"; case "안녕하세요": return "ko"; case "中文": return "zh"; default: return "en" }
        }
        XCTAssertEqual(runs.map(\.text).joined(), text)
        XCTAssertEqual(runs.map(\.voice), [.main, .other, .main, .third, .main])
        let missingEnglish = VoiceScheme(name: "日中", main: japanese, secondary: .tingting)
        XCTAssertEqual(LanguageRuns.split("Hello", scheme: missingEnglish), [LanguageRun("Hello", .main)])
        XCTAssertEqual(LanguageRuns.split("不确定", scheme: s, detect: { _ in nil }), [LanguageRun("不确定", .main)])
    }

    func testNumbersSymbolsAndPunctuationKeepExistingOwnership() {
        XCTAssertEqual(LanguageRuns.split("Hello，世界", scheme: scheme), [LanguageRun("Hello，", .other), LanguageRun("世界", .main)])
        XCTAssertEqual(LanguageRuns.split("MP3", scheme: scheme, detect: { _ in "en" }), [LanguageRun("MP", .other), LanguageRun("3", .main)])
        XCTAssertEqual(LanguageRuns.split("Node.js", scheme: scheme, detect: { $0.kind == .latin ? "en" : "zh" }), [LanguageRun("Node", .other), LanguageRun(".", .main, endsInSpokenSymbol: true), LanguageRun("js", .other)])
        XCTAssertEqual(LanguageRuns.split("https://", scheme: scheme), [LanguageRun("https", .other), LanguageRun("://", .main)])
        for text in ["。，！？", "@#$", "1234", "", "  "] {
            XCTAssertEqual(LanguageRuns.split(text, scheme: scheme), [LanguageRun(text, .main)])
        }
        var englishMain = VoiceScheme(name: "英中", main: .samantha, secondary: .tingting)
        englishMain.numbers = .digits
        XCTAssertTrue(englishMain.runs("1234", rules: RuleBook([])).allSatisfy { $0.voice == .main })
        let plan = ApplePlanner.plan("<speak>。，</speak>", scheme: scheme, rules: RuleBook([]), map: .measured)
        XCTAssertEqual(plan.pieces.map(\.voice), [.main])
        XCTAssertEqual(plan.pieces.map(\.text).joined(), "。，")
    }

    func testLanguageGroupsAndDuplicateValidation() {
        for lang in ["zh-CN", "zh-TW", "zh-Hant", "yue-HK", "YUE_hk"] { XCTAssertEqual(LanguageRuns.languageGroup(lang), "zh") }
        XCTAssertEqual(LanguageRuns.languageGroup("en-GB"), "en")
        XCTAssertEqual(scheme.role(forLanguage: "zh-Hant"), .main)
        var duplicate = scheme
        duplicate.third = VoiceEntry(id: japanese.id, name: "粤语", lang: "yue-HK")
        XCTAssertTrue(duplicate.hasDuplicateLanguages)
        XCTAssertNil(duplicate.clamped().third)
        duplicate.third = VoiceEntry(id: japanese.id, name: "英国英语", lang: "en-GB")
        XCTAssertTrue(duplicate.hasDuplicateLanguages)
        XCTAssertFalse(scheme.hasDuplicateLanguages)
    }

    func testSerializationPreservesThirdAndReadsOldSchemes() throws {
        var s = scheme
        s.thirdBoost = 1.7
        XCTAssertEqual(try JSONDecoder().decode(VoiceScheme.self, from: JSONEncoder().encode(s)), s)
        let old = """
        {"name":"旧方案","main":{"id":"main","name":"中文","lang":"zh-CN"}}
        """
        let decoded = try JSONDecoder().decode(VoiceScheme.self, from: Data(old.utf8))
        XCTAssertNil(decoded.third)
        XCTAssertEqual(decoded.thirdRate, 1)
    }

    func testThirdReachesBackendAndMissingUnusedVoiceDoesNotBlock() {
        defer { SystemVoice.configureBackend(nil) }
        for missing in [false, true] {
            let backend = SpeechBackendTests.FakeBackend()
            if missing { backend.missing.insert(japanese.id) }
            SystemVoice.configureBackend { backend }
            let status = BoostSynthesis.runPieces(ssml: "<speak>Hello，今日は晴れです。1234</speak>", scheme: scheme,
                settings: BoostSettings(), rules: RuleBook([]), main: SystemVoice(), other: SystemVoice(), third: SystemVoice(), isCancelled: { false }) { _ in }
            XCTAssertEqual(status, missing ? .noVoice : .ok)
            if missing { XCTAssertTrue(backend.requests.isEmpty) }
            else { XCTAssertEqual(backend.requests.map { $0.voice.id }, [VoiceEntry.samantha.id, japanese.id, VoiceEntry.tingting.id]) }
            backend.requests = []
            XCTAssertEqual(BoostSynthesis.runPieces(ssml: "<speak>Hello</speak>", scheme: scheme,
                settings: BoostSettings(), rules: RuleBook([]), main: SystemVoice(), other: SystemVoice(), isCancelled: { false }) { _ in }, .ok)
        }
    }

    func testLatinLanguagesAreDetectedInsteadOfForcedToEnglish() {
        let french = VoiceEntry(id: "fr", name: "法语", lang: "fr-FR")
        let german = VoiceEntry(id: "de", name: "德语", lang: "de-DE")
        let s = VoiceScheme(name: "英法德", main: .samantha, secondary: french, third: german)
        let frenchText = "Bonjour tout le monde"
        let germanText = "Guten Morgen meine Damen und Herren"
        XCTAssertEqual(LanguageRuns.split(frenchText, scheme: s), [LanguageRun(frenchText, .other)])
        XCTAssertEqual(LanguageRuns.split(germanText, scheme: s), [LanguageRun(germanText, .third)])
        XCTAssertEqual(LanguageRuns.split("안녕하세요", scheme: VoiceScheme(name: "英韩", main: .samantha, secondary: korean)),
                       [LanguageRun("안녕하세요", .other)])
    }

    func testSpokenDotDoesNotBecomeSentencePauseAfterLanguageFallback() {
        let plan = ApplePlanner.plan("<speak>Node.js</speak>", scheme: scheme, rules: RuleBook([]), map: .measured) {
            $0.text == "js" ? "en" : "zh"
        }
        XCTAssertEqual(plan.segments, [.main, .other])
        XCTAssertEqual(plan.switchCapMs, [0])
    }

    func testNonLatinBlockKeepsPunctuationContextAndNumbersAreSeparate() {
        var contexts: [String] = []
        let text = "東京、今日は2026年です。"
        let runs = LanguageRuns.split(text, scheme: scheme) { part in
            contexts.append(part.text)
            return "ja"
        }
        XCTAssertEqual(contexts, ["東京、今日は", "年です"])
        XCTAssertEqual(runs, [LanguageRun("東京、今日は", .third), LanguageRun("2026", .main), LanguageRun("年です。", .third)])
        XCTAssertEqual(runs.map(\.text).joined(), text)
    }

    func testWordConnectorsAndAddressDetection() {
        for word in ["e-mail", "well-known", "don't", "I'm", "it's", "it’s"] {
            XCTAssertEqual(LanguageRuns.textParts(word), [.init(text: word, kind: .latin)])
        }
        for (text, expected) in [("Hello,world", ["Hello", "world"]), ("中文-English", ["中文", "English"]),
                                 ("Visit https://example.com now", ["Visit", "https://example.com", "now"]),
                                 ("user@example.com", ["user@example.com"])] {
            var inputs: [String] = []
            let runs = LanguageRuns.split(text, scheme: scheme) { part in
                inputs.append(part.text)
                return part.kind == .latin ? "en" : "zh"
            }
            XCTAssertEqual(inputs, expected, text)
            XCTAssertEqual(runs.map(\.text).joined(), text)
            if text.contains(".com") {
                XCTAssertTrue(runs.contains(LanguageRun(".", .main, endsInSpokenSymbol: true)))
            }
        }
    }

    func testQuotedSentencesWithSystemDetection() {
        XCTAssertEqual(LanguageRuns.split("小明说：“今日はいい天気ですね。”", scheme: scheme),
                       [LanguageRun("小明说：", .main), LanguageRun("“今日はいい天気ですね。”", .third)])
        XCTAssertEqual(LanguageRuns.split("他说：“Hello world!”然后离开了。", scheme: scheme),
                       [LanguageRun("他说：", .main), LanguageRun("“Hello world!”", .other), LanguageRun("然后离开了。", .main)])
        XCTAssertEqual(ApplePlanner.switchPause(after: "“Hello world!”", speed: 1), 240)
    }

    func testNumericSeparatorsRemainInNumberUnits() {
        for number in ["3.14", "1,234.56", "27.1.2", "１２.３４", "12:30", "2026-12-12", "192.168.1.1"] {
            let parts = LanguageRuns.textParts("Hello " + number)
            XCTAssertTrue(parts.contains { $0.kind == .number && $0.text == number })
            var detected: [String] = []
            let runs = LanguageRuns.split("Hello " + number, scheme: scheme) {
                detected.append($0.text)
                return "en"
            }
            XCTAssertEqual(detected, ["Hello"])
            XCTAssertEqual(runs, [LanguageRun("Hello ", .other), LanguageRun(number, .main)])
        }
    }

    func testDetectionSessionCachesExactInputsIncludingUnknownWithoutSharingRequests() {
        var calls = 0
        let session = LanguageRuns.DetectionSession { part in
            calls += 1
            return part.text == "Hello" ? "en" : nil
        }
        let hello = LanguageRuns.TextPart(text: "Hello", kind: .latin)
        let unknown = LanguageRuns.TextPart(text: "C", kind: .latin)
        XCTAssertEqual(session.detect(hello), "en")
        XCTAssertEqual(session.detect(hello), "en")
        XCTAssertNil(session.detect(unknown))
        XCTAssertNil(session.detect(unknown))
        XCTAssertEqual(calls, 2)
        XCTAssertNil(session.detect(.init(text: "123", kind: .number)))
        XCTAssertEqual(calls, 2)
        let independent = LanguageRuns.DetectionSession { _ in calls += 1; return "fr" }
        XCTAssertEqual(independent.detect(hello), "fr")
        XCTAssertEqual(calls, 3)
    }

    func testReusedRecognizerMatchesFreshRecognitionAcrossLanguagesAndUnknownText() {
        let session = LanguageRuns.DetectionSession()
        let samples = ["Hello everyone", "打开设置", "今日は晴れです。", "C", "Bonjour tout le monde",
                       "안녕하세요", "Guten Morgen meine Damen und Herren", "Safari", "東京", "Wi-Fi"]
        for text in samples {
            let kind: LanguageRuns.TextPart.Kind = text.first.map { LanguageRuns.isLatin($0) } == true ? .latin : .nonLatin
            let part = LanguageRuns.TextPart(text: text, kind: kind)
            XCTAssertEqual(session.detect(part), LanguageRuns.detectedLanguage(part), text)
        }
    }

    func testSingleVoiceSkipsDetectionAndPreservesAllText() {
        let text = "Hello 你好、今日は123.45円です。"
        let single = VoiceScheme(name: "单声音", main: .tingting, secondary: nil)
        XCTAssertEqual(LanguageRuns.split(text, scheme: single, detect: { _ in XCTFail("没有可切换的声音，无须检测"); return nil }),
                       [LanguageRun(text, .main)])
    }

    func testPlannerSharesDetectionAcrossSSMLNodesWithoutChangingText() {
        var calls = 0
        let plan = ApplePlanner.plan("<speak><s>Hello</s><s>Hello</s></speak>", scheme: scheme, rules: RuleBook([]), map: .measured) { _ in
            calls += 1
            return "en"
        }
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(plan.pieces.map(\.text).joined(), "HelloHello")
        XCTAssertEqual(plan.segments, [.other])
    }

    func testUnmatchedLatinFallsBackToConfiguredEnglish() {
        for language in ["sk", "ca", nil] as [String?] {
            for text in ["temp", "flac"] {
                XCTAssertEqual(LanguageRuns.split(text, scheme: scheme, detect: { _ in language }), [LanguageRun(text, .other)])
            }
        }
        let englishThird = VoiceScheme(name: "日中英", main: japanese, secondary: .tingting, third: .samantha)
        XCTAssertEqual(LanguageRuns.split("temp", scheme: englishThird, detect: { _ in "sk" }), [LanguageRun("temp", .third)])
        let noEnglish = VoiceScheme(name: "中日", main: .tingting, secondary: japanese)
        XCTAssertEqual(LanguageRuns.split("temp", scheme: noEnglish, detect: { _ in "sk" }), [LanguageRun("temp", .main)])
        XCTAssertEqual(LanguageRuns.split("未知文字", scheme: scheme, detect: { _ in "ko" }), [LanguageRun("未知文字", .main)])
    }

    func testMatchedLatinLanguageTakesPriorityEvenWhenMainVoiceMatches() {
        let slovak = VoiceEntry(id: "sk", name: "斯洛伐克语", lang: "sk-SK")
        let s = VoiceScheme(name: "斯英日", main: slovak, secondary: .samantha, third: japanese)
        XCTAssertEqual(LanguageRuns.split("temp", scheme: s, detect: { _ in "sk" }), [LanguageRun("temp", .main)])
        let other = VoiceScheme(name: "中斯英", main: .tingting, secondary: slovak, third: .samantha)
        XCTAssertEqual(LanguageRuns.split("temp", scheme: other, detect: { _ in "sk" }), [LanguageRun("temp", .other)])
    }

    func testReportedFolderAndFilenameRouteLatinWordsToEnglish() {
        XCTAssertEqual(LanguageRuns.split("temp 文件夹", scheme: scheme),
                       [LanguageRun("temp ", .other), LanguageRun("文件夹", .main)])
        let text = "梅花三弄 - 姜育恒.flac 168.1 MB Flac Audio File 2026年12月6日 10:56"
        let runs = LanguageRuns.split(text, scheme: scheme)
        XCTAssertEqual(runs.map(\.text).joined(), text)
        XCTAssertTrue(runs.contains { $0.voice == .other && $0.text.contains("flac") })
        XCTAssertTrue(runs.contains { $0.voice == .other && $0.text.contains("MB Flac Audio File") })
        XCTAssertTrue(runs.contains { $0.voice == .main && $0.text.contains("168.1") })
        let plan = ApplePlanner.plan("<speak>" + text + "</speak>", scheme: scheme, rules: RuleBook([]), map: .measured)
        XCTAssertTrue(plan.pieces.contains { $0.voice == .other && $0.text.contains("flac") })
    }

    func testNonLatinFilenameDotUsesMainVoiceWithoutSentencePause() {
        let chineseSecondary = VoiceScheme(name: "英中", main: .samantha, secondary: .tingting)
        let text = "姜育恒.flac"
        let detect: (LanguageRuns.TextPart) -> String? = { $0.kind == .latin ? "ca" : "zh" }
        let runs = LanguageRuns.split(text, scheme: chineseSecondary, detect: detect)
        XCTAssertEqual(runs, [LanguageRun("姜育恒", .other), LanguageRun(".", .main, endsInSpokenSymbol: true), LanguageRun("flac", .main)])
        let plan = ApplePlanner.plan("<speak>" + text + "</speak>", scheme: scheme,
                                     rules: RuleBook([]), map: .measured, detectLanguage: detect)
        XCTAssertEqual(plan.pieces.map(\.voice), [.main, .main, .other])
        XCTAssertEqual(plan.pieces.map(\.text), ["姜育恒", ".", "flac"])
        XCTAssertEqual(plan.pieceCapMs, [0, 0])
        XCTAssertEqual(plan.switchCapMs, [0])
        let sentence = ApplePlanner.plan("<speak>你好. Hello</speak>", scheme: scheme,
                                         rules: RuleBook([]), map: .measured, detectLanguage: detect)
        XCTAssertEqual(sentence.switchCapMs, [240])
    }

    func testURLDotsAreSpokenSymbolsIncludingInternationalDomainNames() {
        for text in ["example.com", "例子.com", "example.中国", "例子.中国", "123.com"] {
            let runs = LanguageRuns.split(text, scheme: scheme) { $0.kind == .latin ? "en" : "zh" }
            XCTAssertEqual(runs.map(\.text).joined(), text)
            XCTAssertTrue(runs.contains { $0.text == "." && $0.voice == .main && $0.endsInSpokenSymbol }, text)
            let plan = ApplePlanner.plan("<speak>" + text + "</speak>", scheme: scheme,
                                         rules: RuleBook([]), map: .measured) { $0.kind == .latin ? "en" : "zh" }
            XCTAssertTrue(plan.pieces.contains { $0.text == "." && $0.voice == .main }, text)
            let expected: [Int?] = text.hasPrefix("example.") ? [30, 0] : [0, 0]
            XCTAssertEqual(plan.pieceCapMs, expected, text)
        }
    }

    func testNumericExtensionKeepsDigitsOnMainVoice() {
        let text = "你好.3gp"
        let runs = LanguageRuns.split(text, scheme: scheme) { $0.kind == .latin ? nil : "zh" }
        XCTAssertEqual(runs, [LanguageRun("你好", .main), LanguageRun(".", .main, endsInSpokenSymbol: true),
                              LanguageRun("3", .main), LanguageRun("gp", .other)])
        let plan = ApplePlanner.plan("<speak>" + text + "</speak>", scheme: scheme,
                                     rules: RuleBook([]), map: .measured) { $0.kind == .latin ? nil : "zh" }
        XCTAssertEqual(plan.pieces.map(\.text), ["你好", ".", "3", "gp"])
        XCTAssertEqual(plan.pieceCapMs, [0, 0, 30])
    }

    func testFilenameDotAfterSymbolSequencesStaysSeparateAndHasNoSentencePause() {
        for stem in ["带着铁路到大明(灵灵吼)", "带着铁路到大明（灵灵吼）", "书名[作者]", "书名（作者[修订]）", "书名【修订】", "书名{修订}", "书名“修订”", "书名_", "书名-", "书名@#", "书名(修订)_", "书名(修订)   ", "书名右括号\t", "书名右括号　"] {
            let text = stem + ".txt"
            let detect: (LanguageRuns.TextPart) -> String? = { $0.kind == .latin ? "en" : "zh" }
            let parts = LanguageRuns.textParts(text)
            XCTAssertEqual(parts.map(\.text).joined(), text)
            XCTAssertTrue(parts.contains { $0.text == "." && $0.kind == .main }, text)
            let runs = LanguageRuns.split(text, scheme: scheme, detect: detect)
            XCTAssertEqual(runs, [LanguageRun(stem, .main), LanguageRun(".", .main, endsInSpokenSymbol: true), LanguageRun("txt", .other)], text)
            for cut in [PieceCut.none, .sentence, .clause] {
                let plan = ApplePlanner.plan("<speak>" + text + "</speak>", scheme: scheme, rules: RuleBook([]), map: .measured, cutAt: cut, detectLanguage: detect)
                XCTAssertEqual(plan.pieces.map(\.text), [stem, ".", "txt"], text)
                XCTAssertEqual(plan.pieceCapMs, [0, 0], text)
            }
        }
    }

    func testVoiceOverExpandedBracketsKeepRawDotInSeparateBackendRequest() {
        let prefix = "带着铁路到大明  左括号   灵灵吼  右括号   "
        let ssml = "<speak><prosody pitch=\"+0.0%\" rate=\"219.99998%\" volume=\"+0.0dB\"><lang xml:lang=\"cmn\"><voice name=\"\">" + prefix + ".txt</voice></lang></prosody></speak>"
        let plan = ApplePlanner.plan(ssml, scheme: scheme, rules: RuleBook([]), map: .measured, cutAt: .sentence)
        XCTAssertEqual(plan.pieces.map(\.text), [prefix, ".", "txt"])
        XCTAssertEqual(plan.pieces.map(\.voice), [.main, .main, .other])
        XCTAssertEqual(plan.pieceCapMs, [0, 0])
        let backend = SpeechBackendTests.FakeBackend()
        SystemVoice.configureBackend { backend }
        defer { SystemVoice.configureBackend(nil) }
        var settings = BoostSettings()
        settings.cutAt = .sentence
        let status = BoostSynthesis.runPieces(ssml: ssml, scheme: scheme, settings: settings, rules: RuleBook([]),
            main: SystemVoice(), other: SystemVoice(), third: SystemVoice(), isCancelled: { false }) { _ in }
        XCTAssertEqual(status, .ok)
        let texts = backend.requests.map { ($0.ssml ?? "").replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression) }
        XCTAssertEqual(texts, [prefix, ".", "txt"])
        XCTAssertEqual(backend.requests.map { $0.voice.id }, [VoiceEntry.tingting.id, VoiceEntry.tingting.id, VoiceEntry.samantha.id])
    }

    func testClosingBracketBeforeOrdinaryPeriodKeepsSentencePause() {
        for text in ["说明(补充). Hello", "说明(补充).", "说明(补充)...Hello", "说明(补充) . Hello", "说明(补充)\n.Hello", "说明(补充)….Hello", "说明(补充)。.Hello"] {
            let runs = LanguageRuns.split(text, scheme: scheme) { $0.kind == .latin ? "en" : "zh" }
            XCTAssertEqual(runs.map(\.text).joined(), text)
            XCTAssertFalse(runs.contains { $0.endsInSpokenSymbol }, text)
        }
        let plan = ApplePlanner.plan("<speak>说明(补充). Hello</speak>", scheme: scheme, rules: RuleBook([]), map: .measured) { $0.kind == .latin ? "en" : "zh" }
        XCTAssertEqual(plan.switchCapMs, [240])
    }

    func testSamples() {
        XCTAssertTrue(VoiceSamples.text(for: "ja-JP").contains("こんにちは"))
        XCTAssertTrue(VoiceSamples.text(for: "en-GB").contains("Hello"))
        XCTAssertTrue(VoiceSamples.text(for: "yue-HK").contains("你好"))
        XCTAssertTrue(VoiceSamples.text(for: "ko-KR").isEmpty)
        XCTAssertTrue(VoiceSamples.mixed.contains("1234"))
        XCTAssertTrue(VoiceSamples.mixed.contains("今日は晴れです"))
    }
}
