import Foundation

/// One request as the system voice reads it: VoiceOver's own SSML, handed to the system voice, so that its pauses
/// (`<break>`, sentences, paragraphs, punctuation) come out exactly as when VoiceOver reads that voice itself: the
/// system voice shortens them with the speaking rate (a 500 ms break lasts 459 ms at the normal rate, 108 ms at the
/// fastest; measured), which silence of our own did not.
///
/// What changes on the way: the rate (VoiceOver's speed, capped at what the system voice can do, see `VoiceOverRate`), the
/// text (reading rules; the other language wrapped in `<voice name="…">`, which the system voice switches to by itself),
/// and language/voice tags of VoiceOver's are dropped (the scheme decides the voices). The same request also comes as
/// `pieces`, one for each stretch of one voice, for a synthesizer per voice (`BoostSynthesis.runPieces`).
public struct ApplePlan: Equatable {
    /// For `AVSpeechUtterance(ssmlRepresentation:)`.
    public var ssml: String
    /// The request cut where the voices switch (and, with `PieceCut`, after punctuation): each piece a whole SSML of
    /// its own for its voice alone (no `<voice>`), the elements still open at a cut closed at its end and opened again
    /// at the start of the next.
    public var pieces: [ApplePiece]
    /// The pause where piece i ends and i+1 begins, as `switchCapMs` (a cut after punctuation: that mark's pause).
    public var pieceCapMs: [Int?]
    /// 对应衔接是否在变速后按播放时长处理。
    public var pieceFixedPause: [Bool]
    /// The voices in the order the system voice reads them. It ends every stretch of one voice with an empty buffer
    /// (breaks and sentences do not), so the n-th stretch of audio belongs to `segments[n]`.
    public var segments: [RunVoice]
    /// The pause where segment i ends and i+1 begins: nil = as the system voice makes it (VoiceOver's own pause there, a
    /// break or a new sentence), else in ms (`ApplePlanner.switchPause`, see `Trimmer.endStretch`).
    public var switchCapMs: [Int?]
    public var switchFixedPause: [Bool]
    /// The request starts / ends with a `<break>`: that silence is VoiceOver's and must not be trimmed.
    public var keepLeading: Bool
    public var keepTrailing: Bool
    /// Anything to say at all (else it is a spacer of breaks only).
    public var hasText: Bool
    /// The speed (x normal) the main voice reads at.
    public var speed: Double
}

/// One voice's stretch of a request (`ApplePlan.pieces`).
public struct ApplePiece: Equatable {
    public var voice: RunVoice
    public var ssml: String
    /// Its words without the markup, and the speed (x normal) they start at: for reading it as plain text should the
    /// system voice not take the SSML.
    public var text: String
    public var speed: Double
}

/// Where a long stretch of one voice is cut as well (`BoostSettings.cutAt`): each part is an utterance of its own, made
/// only when playback needs it. Smaller bursts cost less power (`-splitBench`), but each part ends as a sentence does:
/// right after a full stop, not after a comma (by ear).
public enum PieceCut: String, Codable, CaseIterable {
    case none, sentence, clause
}

public enum ApplePlanner {
    #if os(macOS)
    /// Mac 方案可配置无标点换声音的衔接时间。iOS 保留原来的无额外停顿行为。
    public static let switchPauseMs = 30
    #else
    public static let switchPauseMs = 0
    #endif

    /// The pause where the voices switch after a punctuation mark, in ms at the normal speed: the main voice's own pause
    /// there. Each voice ends its piece as an utterance, which keeps almost none of it (28-44 ms where Tingting reading
    /// on makes 184-308 ms), and Samantha makes none at Chinese marks at all. Measured with Tingting between two words
    /// on an iPad (iPadOS 26.7, `-joinTest`): 308 ms for ，、；：,;: and 240 ms for 。！？….!?.
    static let clausePauseMs = 300, sentencePauseMs = 240
    static let clauseMarks: Set<Character> = ["，", "、", "；", "：", ",", ";", ":"]
    static let sentenceMarks: Set<Character> = ["。", "！", "？", "…", ".", "!", "?"]

    /// The least a part cut off (`cut`) has to say, in letters and digits; shorter ones stay with what follows.
    static let minCutLength = 4
    /// Closing quotes and brackets: after a mark they stay with the part it ends.
    static let closers: Set<Character> = ["”", "’", "」", "』", "）", "》", "】", ")", "]", "\"", "'"]

    /// `text` cut after its sentence marks (`.clause`: its clause marks too, bar the 、 of a list), each part keeping its
    /// marks and the closing quotes and brackets after them. A Western mark only before white space ("3.5", "1,000" and
    /// "Node.js" stay whole). The parts joined give `text` back.
    public static func cut(_ text: String, at marks: PieceCut) -> [String] {
        guard marks != .none else { return [text] }
        let chars = Array(text)
        func isMark(_ c: Character) -> Bool {
            sentenceMarks.contains(c) || (marks == .clause && clauseMarks.contains(c) && c != "、")
        }
        var parts: [String] = []
        var start = 0, said = 0
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c.isLetter || c.isNumber { said += 1 }
            i += 1
            guard isMark(c) else { continue }
            var end = i
            while end < chars.count, isMark(chars[end]) || closers.contains(chars[end]) { end += 1 }
            if c.isASCII {
                guard end < chars.count, chars[end].isWhitespace else { continue }
            }
            while end < chars.count, chars[end].isWhitespace { end += 1 }
            i = end
            guard said >= minCutLength, chars[end...].contains(where: { $0.isLetter || $0.isNumber }) else { continue }
            parts.append(String(chars[start..<end]))
            start = end
            said = 0
        }
        if start < chars.count || parts.isEmpty { parts.append(String(chars[start...])) }
        return parts
    }

    /// 无标点衔接返回最终播放时长；标点停顿仍按朗读语速换算。
    public static func switchPause(after text: String, speed: Double, pauseMs: Int = switchPauseMs) -> Int {
        if let punctuation = punctuationPause(after: text) {
            return Int((Double(punctuation) / max(speed, 0.1)).rounded())
        }
        #if os(macOS)
        return min(100, max(0, pauseMs))
        #else
        return 0
        #endif
    }

    static func punctuationPause(after text: String) -> Int? {
        guard text.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
        #if os(macOS)
        // 换语音时，句末标点后的右引号、右括号不应遮住原有停顿。
        guard let end = text.last(where: { !$0.isWhitespace && !closers.contains($0) }) else { return nil }
        #else
        guard let end = text.trimmingCharacters(in: .whitespaces).last else { return nil }
        #endif
        if clauseMarks.contains(end) { return clausePauseMs }
        if sentenceMarks.contains(end) { return sentencePauseMs }
        return nil
    }

    /// The pause (ms) at a cut after `part` (`cut`), read at `speed`: its mark's, as where the voices switch.
    static func cutPause(after part: String, speed: Double) -> Int {
        switchPause(after: String(part.reversed().drop { closers.contains($0) || $0.isWhitespace }.reversed()), speed: speed)
    }

    #if os(macOS)
    private static let dottedDigits: NSRegularExpression = {
        let group = #"(?:<say-as\s+interpret-as\s*=\s*(?:"digits"|'digits')\s*>[0-9]+</say-as\s*>|[0-9]++)"#
        return try! NSRegularExpression(pattern: "(?<![0-9])" + group + "(?:\\." + group + ")+")
    }()

    // Mac VoiceOver can wrap each group of digits separately, leaving decimal and version dots as punctuation.
    private static func joinMarkedDecimals(_ ssml: String, scheme: VoiceScheme) -> String {
        guard LanguageRuns.isChinese(scheme.language), ssml.contains("<say-as"), ssml.contains(".") else { return ssml }
        let result = NSMutableString(string: ssml)
        for match in dottedDigits.matches(in: ssml, range: NSRange(ssml.startIndex..., in: ssml)).reversed() {
            let number = result.substring(with: match.range)
            guard number.contains("<") else { continue }
            let replacement: String
            if scheme.numbers == .system {
                // Keep the system's digit instructions and give the separator its spoken name.
                replacement = number.replacingOccurrences(of: ".", with: Numbers.Style.chinese(for: scheme.language).point)
            } else {
                // Let reading rules and the scheme's number mode see the whole number, including its fraction.
                replacement = number.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            }
            result.replaceCharacters(in: match.range, with: replacement)
        }
        return result as String
    }
    #endif

    /// `ssml` is VoiceOver's request (or our own for a preview). `cutAt`: where else the pieces are cut.
    public static func plan(_ ssml: String, scheme: VoiceScheme, rules: RuleBook, map: RateMap, cutAt: PieceCut = .none,
                            switchPauseMs: Int? = nil, detectLanguage: ((LanguageRuns.TextPart) -> String?)? = nil) -> ApplePlan {
        #if os(macOS)
        let ssml = joinMarkedDecimals(ssml, scheme: scheme)
        #endif
        let detector = LanguageRuns.DetectionSession(threshold: scheme.effectiveChineseThresholdPercent, compute: detectLanguage)
        let ns = ssml as NSString
        let re = try! NSRegularExpression(pattern: "<[^>]*>|[^<]+")
        var out = ""
        var runs: [(voice: RunVoice, text: String, pauseBefore: Bool, endsInSpokenSymbol: Bool)] = []
        // a <break>, or a sentence or paragraph boundary, since the last text: VoiceOver's pause, to be kept even where the
        // voice switches there ("App Store", 800 ms, "轻点两下以打开"; "Safari" / "按钮")
        var pauseAhead = false
        var spaceAhead = false
        var rateStack: [Double] = [] // speed (x normal) of the open <prosody> elements
        var speed: Double?
        var meaningful: [Bool] = [] // per kept token: true for a <break>, false for text (to find leading/trailing breaks)
        var sawSpeak = false

        func currentSpeed() -> Double { rateStack.last ?? 1 }

        // the pieces: everything goes into the current one, and the elements open at a cut are closed there and opened
        // again in the next
        var pieces: [ApplePiece] = []
        var body = ""
        var bodyVoice: RunVoice?
        var bodyText = ""
        var bodySpeed = 1.0
        var bodyEndsInSpokenSymbol = false
        var open: [(name: Substring, tag: String)] = []
        var cutAfter = Set<Int>() // the pieces that end at a cut after punctuation, not where the voices switch
        func emit(_ t: String) { out += t; body += t }
        func emitTag(_ t: String, name: Substring, lower: String) {
            emit(t)
            if lower.hasPrefix("</") {
                if let i = open.lastIndex(where: { $0.name == name }) { open.removeSubrange(i...) }
            } else if !lower.hasSuffix("/>") {
                open.append((name, t))
            }
        }
        func closePiece(atCut: Bool = false) {
            guard let v = bodyVoice else { return }
            if atCut { cutAfter.insert(pieces.count) }
            pieces.append(ApplePiece(voice: v, ssml: body + open.reversed().map { "</\($0.name)>" }.joined(), text: bodyText, speed: bodySpeed))
            body = open.map(\.tag).joined()
            bodyText = ""
        }

        for m in re.matches(in: ssml, range: NSRange(location: 0, length: ns.length)) {
            let tok = ns.substring(with: m.range)
            if tok.hasPrefix("<?") || tok.hasPrefix("<!") { continue } // declarations, comments
            if tok.hasPrefix("<") {
                let lower = tok.lowercased()
                let name = lower.dropFirst(lower.hasPrefix("</") ? 2 : 1).prefix { $0.isLetter || $0 == "-" || $0 == ":" }
                switch name {
                case "lang", "voice", "audio":
                    continue // the scheme decides the voices
                case "speak":
                    if !lower.hasPrefix("</") { sawSpeak = true }
                    emitTag(withoutLang(tok), name: name, lower: lower)
                case "prosody":
                    if lower.hasPrefix("</") {
                        if !rateStack.isEmpty { rateStack.removeLast() }
                        emitTag(tok, name: name, lower: lower)
                    } else {
                        var t = withoutLang(tok)
                        var s = currentSpeed()
                        if let r = SSML.attribute("rate", in: tok) {
                            s = min(SSML.rate(r), map.maxMultiplier)
                            if speed == nil { speed = s }
                            t = replacing(attribute: "rate", in: t, with: percent(s))
                        }
                        if !tok.hasSuffix("/>") { rateStack.append(s) }
                        emitTag(t, name: name, lower: lower)
                    }
                case "break":
                    meaningful.append(true)
                    pauseAhead = true
                    emitTag(tok, name: name, lower: lower)
                case "s", "p":
                    pauseAhead = true
                    emitTag(withoutLang(tok), name: name, lower: lower)
                default:
                    emitTag(withoutLang(tok), name: name, lower: lower)
                }
                continue
            }
            // text: rules and numbers, then the other language's stretches to the secondary voice
            let text = decode(tok)
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                // white space between two inline elements still parts their words ("<prosody>Hello</prosody>
                // <prosody>world</prosody>"); a single space, written only if more text follows
                if !text.isEmpty && !runs.isEmpty { spaceAhead = true }
                continue
            }
            if spaceAhead { emit(" "); spaceAhead = false }
            let pieces = scheme.runs(text, rules: rules, detect: detector.detect)
            guard pieces.contains(where: { !$0.text.isEmpty }) else { continue }
            meaningful.append(false)
            for p in pieces where !p.text.isEmpty {
                // a capital letter the split left on its own ("C 语言"): read as the letter, not "capital C" / "大写C"
                // (a request that is nothing but the letter, VoiceOver moving by character, stays as it is)
                var text = pieces.count > 1 ? LanguageRuns.lowercasingLoneCapital(p.text) : p.text
                let reader = scheme.entry(for: p.voice)?.lang
                if let lang = reader, !LanguageRuns.isChinese(lang) { text = LanguageRuns.westernPunctuation(text) }
                runs.append((p.voice, text, pauseAhead && !runs.isEmpty, p.endsInSpokenSymbol))
                pauseAhead = false
                // nested rates are absolute for the system voice (measured): the main speed times the relative one
                let rel = scheme.relativeRate(for: p.voice)
                let otherSpeed = p.voice != .main && scheme.entry(for: p.voice) != nil && abs(rel - 1) > 0.001 ? min(currentSpeed() * rel, map.maxMultiplier) : nil
                if p.voice != .main, let id = scheme.entry(for: p.voice)?.id {
                    out += otherSpeed.map { "<voice name=\"\(id)\"><prosody rate=\"\(percent($0))\">\(encode(text))</prosody></voice>" }
                        ?? "<voice name=\"\(id)\">\(encode(text))</voice>"
                } else {
                    out += encode(text)
                }
                for (k, part) in cut(text, at: cutAt).enumerated() {
                    if bodyVoice != p.voice {
                        closePiece()
                        bodyVoice = p.voice
                        bodySpeed = currentSpeed()
                    } else if k == 0 && !bodyText.isEmpty && (p.endsInSpokenSymbol || bodyEndsInSpokenSymbol) {
                        // 符号即便和前后文字同属主声音，也单独合成，避免“姜育恒.”被读成句末。
                        closePiece()
                        bodySpeed = currentSpeed()
                    } else if k > 0 {
                        closePiece(atCut: true)
                        bodySpeed = currentSpeed()
                    }
                    bodyEndsInSpokenSymbol = p.endsInSpokenSymbol
                    bodyText += part
                    if let s = otherSpeed {
                        if bodyText == part { bodySpeed = s }
                        body += "<prosody rate=\"\(percent(s))\">\(encode(part))</prosody>"
                    } else {
                        body += encode(part)
                    }
                }
            }
        }
        if bodyVoice == nil { bodyVoice = .main } // nothing to say: one piece of breaks only, read by the main voice
        closePiece()
        if !sawSpeak {
            out = "<speak>\(out)</speak>"
            for i in pieces.indices { pieces[i].ssml = "<speak>\(pieces[i].ssml)</speak>" }
        }

        // the stretches as the system voice splits them: consecutive runs of one voice are one
        var segs: [(voice: RunVoice, text: String, pauseBefore: Bool, endsInSpokenSymbol: Bool)] = []
        for r in runs {
            if let last = segs.last, last.voice == r.voice {
                segs[segs.count - 1].text += r.text
                segs[segs.count - 1].endsInSpokenSymbol = r.endsInSpokenSymbol
            } else { segs.append(r) }
        }
        let mainSpeed = speed ?? 1
        let caps: [Int?] = segs.indices.dropLast().map { i in
            // VoiceOver's own pause (a break, a new sentence) where the voices switch: kept as the system voice makes it
            if segs[i + 1].pauseBefore { return nil }
            if segs[i].endsInSpokenSymbol { return 0 }
            return switchPause(after: segs[i].text, speed: mainSpeed,
                               pauseMs: switchPauseMs ?? scheme.effectiveSwitchPauseMs)
        }
        #if os(macOS)
        let fixedPauses = segs.indices.dropLast().map { i in
            !segs[i + 1].pauseBefore && !segs[i].endsInSpokenSymbol && punctuationPause(after: segs[i].text) == nil
        }
        #else
        let fixedPauses = Array(repeating: false, count: caps.count)
        #endif
        var pieceCaps: [Int?] = []
        var pieceFixedPauses: [Bool] = []
        var switchAt = 0
        for i in pieces.indices.dropLast() {
            if cutAfter.contains(i) {
                pieceCaps.append(cutPause(after: pieces[i].text, speed: mainSpeed))
                pieceFixedPauses.append(false)
            } else if pieces[i].voice == pieces[i + 1].voice {
                pieceCaps.append(0) // 同一声音内独立读出的符号，不添加句号停顿。
                pieceFixedPauses.append(false)
            } else {
                pieceCaps.append(switchAt < caps.count ? caps[switchAt] : nil)
                pieceFixedPauses.append(switchAt < fixedPauses.count && fixedPauses[switchAt])
                switchAt += 1
            }
        }
        let hasText = runs.contains { $0.text.contains { $0.isLetter || $0.isNumber } }
        return ApplePlan(ssml: out, pieces: pieces, pieceCapMs: pieceCaps, pieceFixedPause: pieceFixedPauses,
                         segments: segs.map(\.voice), switchCapMs: caps, switchFixedPause: fixedPauses,
                         keepLeading: meaningful.first ?? false, keepTrailing: meaningful.last ?? false,
                         hasText: hasText, speed: mainSpeed)
    }

    /// A minimal SSML of our own from the parsed request (text, breaks, prosody), for when the system voice rejects
    /// VoiceOver's SSML as rewritten.
    public static func rebuild(_ p: SpeechParams) -> String {
        var body = ""
        for seg in p.segments {
            body += encode(seg.text)
            if seg.silenceMs > 0 { body += "<break time=\"\(seg.silenceMs)ms\"/>" }
        }
        return "<speak><prosody rate=\"\(Int((p.rate * 100).rounded()))%\">\(body)</prosody></speak>"
    }

    static func percent(_ speed: Double) -> String { "\(Int((speed * 100).rounded()))%" }

    static func withoutLang(_ tag: String) -> String {
        tag.replacingOccurrences(of: "\\s+xml:lang\\s*=\\s*(\"[^\"]*\"|'[^']*')", with: "", options: .regularExpression)
    }

    static func replacing(attribute name: String, in tag: String, with value: String) -> String {
        tag.replacingOccurrences(of: "\\b\(name)\\s*=\\s*(\"[^\"]*\"|'[^']*')", with: "\(name)=\"\(value)\"", options: .regularExpression)
    }

    static func decode(_ s: String) -> String { SSML.decodeEntities(s) }

    static func encode(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }
}

extension VoiceOverRate {
    /// The SSML a preview sends for VoiceOver's rate slider at `percent`, as VoiceOver itself would.
    public static func previewSSML(_ text: String, percent: Double) -> String {
        "<speak><prosody rate=\"\(Int((speed(percent: percent) * 100).rounded()))%\">\(ApplePlanner.encode(text))</prosody></speak>"
    }
}
