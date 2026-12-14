import Foundation
import NaturalLanguage

/// Which of a scheme's voices reads a stretch of text.
public enum RunVoice: Hashable, CaseIterable {
    /// The main voice.
    case main
    /// 副语音；macOS 按语言大类匹配，iOS 保留旧的双语分配。
    case other
    case third
}

public struct LanguageRun: Equatable {
    public var text: String
    public var voice: RunVoice
    public var endsInSpokenSymbol: Bool

    public init(_ text: String, _ voice: RunVoice, endsInSpokenSymbol: Bool = false) {
        self.text = text
        self.voice = voice
        self.endsInSpokenSymbol = endsInSpokenSymbol
    }
}

/// macOS：字符分段、语言识别、语音匹配分开；数字和读出的符号归主语音，停顿标点沿用合并规则。
/// iOS 继续使用 split(_:mainLanguage:) 的旧双语规则。
public enum LanguageRuns {
    /// 配置判重和文本匹配共用的大语言标识。
    public static func languageGroup(_ code: String) -> String {
        let base = code.lowercased().replacingOccurrences(of: "_", with: "-").split(separator: "-").first.map(String.init) ?? ""
        return base == "yue" || base == "cmn" ? "zh" : base
    }

    public struct TextPart: Hashable {
        public enum Kind: Hashable { case latin, nonLatin, number, main }
        public var text: String
        public var kind: Kind
    }

    /// 只划分文字，不依赖方案。单词内部的撇号、连字符及拉丁词间空格沿用原规则。
    public static func textParts(_ text: String) -> [TextPart] {
        var result: [TextPart] = []
        for piece in latinRuns(Array(text)) {
            if piece.voice == .other {
                result.append(TextPart(text: piece.text, kind: .latin))
                continue
            }
            let chars = Array(piece.text)
            for (i, c) in chars.enumerated() {
                let numericSeparator = ".:-,".contains(c) && i > 0 && i + 1 < chars.count
                    && chars[i - 1].isNumber && !chars[i - 1].isLetter && chars[i + 1].isNumber && !chars[i + 1].isLetter
                // 一、万、京等汉字也有 Unicode 数值属性，必须先按文字处理。
                let kind: TextPart.Kind = c.isLetter ? .nonLatin : c.isNumber || numericSeparator ? .number : .main
                if result.last?.kind == kind {
                    result[result.count - 1].text.append(c)
                } else {
                    result.append(TextPart(text: String(c), kind: kind))
                }
            }
        }
        // 文件名的点可能和括号、引号或其他连续符号同属一个 main 片段。
        // 旁白会把括号展开成名称并在点前插入空格，因此允许点前的水平空白。
        // 点后必须紧接文字/数字；不跨换行，也不拆连续点（省略号）或句末点。
        var separated: [TextPart] = []
        for (i, part) in result.enumerated() {
            if part.kind == .main, part.text.last == ".", part.text.count > 1,
               i > 0, i + 1 < result.count,
               result[i - 1].kind != .main, result[i + 1].kind != .main,
               filenameSymbolPrefix(part.text.dropLast()) {
                separated.append(TextPart(text: String(part.text.dropLast()), kind: .main))
                separated.append(TextPart(text: ".", kind: .main))
            } else { separated.append(part) }
        }
        return separated
    }

    private static func filenameSymbolPrefix(_ text: Substring) -> Bool {
        !text.isEmpty && text.allSatisfy { !$0.isNewline && $0 != "." && $0 != "…" && $0 != "。" }
    }

    public static func detectedLanguage(_ part: TextPart) -> String? {
        switch part.kind {
        case .main, .number: return nil
        case .latin, .nonLatin:
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(part.text)
            return detectedGroup(for: part.text, using: recognizer, threshold: VoiceScheme.defaultChineseThreshold)
        }
    }

    /// 先合并同一语言大类的候选概率，再选择语言，避免简繁中文拆票后输给日语。
    static func dominantLanguageGroup(_ hypotheses: [String: Double], text: String = "", threshold: Int = VoiceScheme.defaultChineseThreshold) -> String? {
        var groups: [String: Double] = [:]
        for (language, probability) in hypotheses where probability.isFinite && probability > 0 {
            groups[languageGroup(language), default: 0] += probability
        }
        let winner = groups.max {
            $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value
        }?.key
        // 日语居首、中文居次且超过方案阈值时，纯汉字优先中文。
        // 旁白会用空格隔开重复的符号名称，片段内部的空格和顿号不算文字。
        if winner == "ja", let zh = groups["zh"], threshold < 50, zh > Double(threshold) / 100,
           groups.allSatisfy({ $0.key == "ja" || $0.value <= zh }),
           text.contains(where: isHan),
           text.allSatisfy({ isHan($0) || $0.isWhitespace || $0 == "、" }) {
            return "zh"
        }
        return winner
    }

    private static func detectedGroup(for text: String, using recognizer: NLLanguageRecognizer, threshold: Int) -> String? {
        // 按所有返回的候选汇总，不先按方案支持的语言过滤。
        let hypotheses = recognizer.languageHypotheses(withMaximum: 100)
        return dominantLanguageGroup(Dictionary(uniqueKeysWithValues: hypotheses.map { ($0.key.rawValue, $0.value) }), text: text, threshold: threshold)
    }

    /// 每个请求独享：复用模型，但每次清空上下文；缓存只保留本次请求的精确输入。
    final class DetectionSession {
        private lazy var recognizer = NLLanguageRecognizer()
        private var cache: [TextPart: String?] = [:]
        private let compute: ((TextPart) -> String?)?

        private let threshold: Int
        init(threshold: Int = VoiceScheme.defaultChineseThreshold, compute: ((TextPart) -> String?)? = nil) {
            self.threshold = threshold
            self.compute = compute
        }

        func detect(_ part: TextPart) -> String? {
            guard part.kind == .latin || part.kind == .nonLatin else { return nil }
            if let cached = cache[part] { return cached }
            let result: String?
            if let compute {
                result = compute(part)
            } else {
                recognizer.reset()
                recognizer.processString(part.text)
                result = LanguageRuns.detectedGroup(for: part.text, using: recognizer, threshold: threshold)
            }
            // 超长或大量不同文本不无限占内存；也缓存“无法识别”，不缓存语音角色。
            if cache.count < 256 && part.text.utf8.count <= 4096 {
                cache.updateValue(result, forKey: part)
            }
            return result
        }
    }

    // 仅匹配明确的网络地址，避免把普通文件名当成域名。朗读仍使用常规分段。
    private static let addressPattern = try! NSRegularExpression(
        pattern: #"(?i)(?:https?://[a-z0-9_~%+/&=#:?.@-]*[a-z0-9_~%/#-]|(?<![a-z0-9._%+-])[a-z0-9._%+-]++@[a-z0-9-]++(?:\.[a-z0-9-]++)+)"#)

    private static func routingParts(_ text: String) -> (parts: [TextPart], addresses: [Int: (end: Int, text: String)]) {
        guard text.contains("@") || text.contains("://") else { return (textParts(text), [:]) }
        var parts: [TextPart] = []
        var addresses: [Int: (end: Int, text: String)] = [:]
        var start = text.startIndex
        for match in addressPattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text) else { continue }
            parts += textParts(String(text[start..<range.lowerBound]))
            let address = String(text[range])
            let first = parts.count
            parts += textParts(address)
            addresses[first] = (parts.count, address)
            start = range.upperBound
        }
        parts += textParts(String(text[start...]))
        return (parts, addresses)
    }

    private static func isKana(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        switch scalar.value {
        case 0x3041...0x3096, 0x309D...0x309F, 0x30A1...0x30FA, 0x30FC...0x30FF,
             0x31F0...0x31FF, 0xFF66...0xFF9D: return true
        default: return false
        }
    }

    /// 空格隔开的纯假名（如颜文字中的“つロ”）不带走相邻汉字。保留顿号和日文混写上下文。
    private static func sharesContext(_ left: String, separator: String, _ right: String) -> Bool {
        guard separator.allSatisfy({ ($0.isWhitespace && !$0.isNewline) || $0 == "、" }) else { return false }
        if separator.contains("、") { return true }
        return !((left.allSatisfy(isKana) && right.allSatisfy(isHan))
              || (left.allSatisfy(isHan) && right.allSatisfy(isKana)))
    }

    /// 先匹配检测语言；拉丁文字未匹配时先尝试英语，其余情况回退主声音。
    public static func split(_ text: String, scheme: VoiceScheme,
                             detect: ((TextPart) -> String?)? = nil) -> [LanguageRun] {
        #if !os(macOS)
        return scheme.secondary == nil ? [LanguageRun(text, .main)] : split(text, mainLanguage: scheme.main.lang)
        #else
        guard scheme.secondary != nil || scheme.third != nil else { return [LanguageRun(text, .main)] }
        let recognize = detect ?? DetectionSession(threshold: scheme.effectiveChineseThresholdPercent).detect
        let (parts, addresses) = routingParts(text)
        var languages = [String?](repeating: nil, count: parts.count)
        var index = 0
        while index < parts.count {
            if let address = addresses[index] {
                let language = recognize(TextPart(text: address.text, kind: .latin))
                for i in index..<address.end where parts[i].kind == .latin { languages[i] = language }
                index = address.end
                continue
            }
            if parts[index].kind == .latin {
                languages[index] = recognize(parts[index])
                index += 1
                continue
            }
            guard parts[index].kind == .nonLatin else { index += 1; continue }
            let start = index
            index += 1
            // 空格和顿号保留片段内部的日文上下文。只把两端文字之间的内容交给检测器。
            while index + 1 < parts.count, parts[index].kind == .main,
                  parts[index + 1].kind == .nonLatin,
                  sharesContext(parts[index - 1].text, separator: parts[index].text, parts[index + 1].text) {
                index += 2
            }
            let context = TextPart(text: parts[start..<index].map(\.text).joined(), kind: .nonLatin)
            let language = recognize(context)
            for i in start..<index where parts[i].kind == .nonLatin { languages[i] = language }
        }
        var raw: [Piece] = []
        var opening = ""
        var quotes = Set<Character>()
        for (i, part) in parts.enumerated() {
            let role = part.kind == .main || part.kind == .number ? RunVoice.main
                : scheme.role(forLanguage: languages[i], fallbackLanguage: part.kind == .latin ? "en" : nil)
            // 文件名或单词内部的点要读出，兼容“姜育恒.flac”；普通停顿标点仍附着邻近文字。
            let afterSymbols = i > 1 && parts[i - 1].kind == .main
                && filenameSymbolPrefix(parts[i - 1].text[...]) && parts[i - 2].kind != .main
            let dotInWord = part.text == "." && i > 0 && i + 1 < parts.count
                && (parts[i - 1].kind != .main || afterSymbols) && parts[i + 1].kind != .main
                && !(parts[i - 1].kind == .number && parts[i + 1].kind == .number)
            if part.kind == .main && !dotInWord {
                // 一组标点可能同时结束上一句并引出下一句，例如 。”：“。
                var trailing = ""
                for c in part.text {
                    let isOpening: Bool
                    if c == "\"" || c == "'" {
                        // 单词内部的撇号已经由 latinRuns 保留。成对引号跨片段跟踪。
                        if quotes.remove(c) != nil {
                            isOpening = false
                        } else {
                            isOpening = i + 1 < parts.count && (i == 0 || !trailing.isEmpty || !opening.isEmpty
                                || parts[i - 1].kind != .latin || parts[i + 1].kind == .latin)
                            if isOpening { quotes.insert(c) }
                        }
                    } else {
                        isOpening = "“‘（【「『《〈〔〖(«".contains(c)
                    }
                    if isOpening || (!opening.isEmpty && c.isWhitespace) {
                        opening.append(c)
                    } else {
                        trailing += opening
                        opening = ""
                        trailing.append(c)
                    }
                }
                if !trailing.isEmpty {
                    raw.append(Piece(text: trailing, voice: .main, spoken: speakable(trailing)))
                }
            } else {
                raw.append(Piece(text: opening + part.text, voice: role, spoken: true, endsInSpokenSymbol: dotInWord))
                opening = ""
            }
        }
        if !opening.isEmpty { raw.append(Piece(text: opening, voice: .main, spoken: false)) }
        return merged(raw, whole: text, punctuationAssigned: true)
        #endif
    }

    /// iOS 的旧分段入口，也用于比较旧行为。
    public static func split(_ text: String, mainLanguage: String) -> [LanguageRun] {
        let raw: [Piece]
        if isChinese(mainLanguage) {
            raw = latinRuns(Array(text))
        } else if mainLanguage.hasPrefix("ja") {
            return [LanguageRun(text, .main)]
        } else {
            raw = hanRuns(Array(text))
        }
        return merged(raw, whole: text)
    }

    /// Chinese of any kind: Mandarin (zh-CN, zh-TW) and Cantonese, which the system voices call "yue-HK" (older systems
    /// "zh-HK").
    public static func isChinese(_ language: String) -> Bool { language.hasPrefix("zh") || language.hasPrefix("yue") }

    /// A letter of the Latin script, accented ones too ("café", "Pokémon", "Zürich"), so a word stays with one voice.
    static func isLatin(_ c: Character) -> Bool {
        guard c.isLetter, let v = c.unicodeScalars.first?.value else { return false }
        return (0x41...0x5A).contains(v) || (0x61...0x7A).contains(v) || (0xC0...0x24F).contains(v) || (0x1E00...0x1EFF).contains(v)
    }

    static func isHan(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value else { return false }
        return (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) || (0x20000...0x2EBEF).contains(v)
            || (0xF900...0xFAFF).contains(v)
    }

    /// Chinese punctuation and full-width punctuation: they belong with the Chinese text around them. Not full-width
    /// letters and digits ("１０"): those are read like their plain forms.
    static func isCJKPunct(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value, !c.isLetter, !c.isNumber else { return false }
        return (0x3000...0x303F).contains(v) || (0xFF00...0xFFEF).contains(v) || "“”‘’…—·".contains(c)
    }

    /// A stretch whose only letter is one Latin capital: lower-cased. The system voices read a capital standing alone
    /// as "capital C" (Samantha) or "大写C" (Tingting), measured; with the stretch around it, or lower-cased, just "C".
    public static func lowercasingLoneCapital(_ s: String) -> String {
        let letters = s.filter { $0.isLetter }
        guard letters.count == 1, let c = letters.first, isLatin(c), c.isUppercase else { return s }
        return s.lowercased()
    }

    /// Chinese pause marks as a Western voice knows them: Samantha passes over "，" and "、" without a pause (16 ms
    /// against 224 ms for ","; measured on an iPad, `-joinTest`).
    public static func westernPunctuation(_ s: String) -> String {
        guard s.contains(where: isCJKPunct) else { return s }
        var out = ""
        for c in s {
            switch c {
            case "，", "、": out += ", "
            case "；": out += "; "
            case "：": out += ": "
            case "。": out += ". "
            case "！": out += "! "
            case "？": out += "? "
            default: out.append(c)
            }
        }
        return out
    }

    /// Marks a pause only (the punctuation NVDA's Dual Voice add-on calls "complex"): never read out on its own.
    static func isPausePunct(_ c: Character) -> Bool { ",.!?;:…\"'`()«»-".contains(c) || isCJKPunct(c) }

    /// Something to read: a letter, a digit or a symbol (@ # / & …), not just spaces and pause punctuation.
    static func speakable(_ text: String) -> Bool {
        text.contains { $0.isLetter || $0.isNumber || !($0.isWhitespace || isPausePunct($0)) }
    }

    /// A stretch before merging. `spoken`: it has something to read out (see `speakable`), or it is the dot inside a word.
    private struct Piece {
        var text: String
        var voice: RunVoice
        var spoken: Bool
        var endsInSpokenSymbol = false
    }

    private static func latinRuns(_ chars: [Character]) -> [Piece] {
        var out: [Piece] = []
        var cur = ""
        func flushMain(beforeLatin: Bool) {
            guard !cur.isEmpty else { return }
            // the dot inside a word ("Node.js", "example.com") is read out, not a full stop
            let inWord = cur == "." && beforeLatin && out.last?.voice == .other
            out.append(Piece(text: cur, voice: .main, spoken: inWord || speakable(cur)))
            cur = ""
        }
        var i = 0
        while i < chars.count {
            guard isLatin(chars[i]) else {
                cur.append(chars[i])
                i += 1
                continue
            }
            var j = i
            while true {
                while j < chars.count && isLatin(chars[j]) { j += 1 }
                // an apostrophe or hyphen inside a word is part of it
                if j + 1 < chars.count, "'’-".contains(chars[j]), isLatin(chars[j + 1]) {
                    j += 1
                    continue
                }
                // words joined by spaces
                var k = j
                while k < chars.count && chars[k] == " " { k += 1 }
                if k > j, k < chars.count, isLatin(chars[k]) {
                    j = k
                    continue
                }
                break
            }
            flushMain(beforeLatin: true)
            out.append(Piece(text: String(chars[i..<j]), voice: .other, spoken: true))
            i = j
        }
        flushMain(beforeLatin: false)
        return out
    }

    private static func hanRuns(_ chars: [Character]) -> [Piece] {
        var out: [Piece] = []
        var cur = ""
        var i = 0
        while i < chars.count {
            guard isHan(chars[i]) else {
                cur.append(chars[i])
                i += 1
                continue
            }
            var j = i
            while j < chars.count {
                let c = chars[j]
                if isHan(c) || isCJKPunct(c) {
                    j += 1
                } else if c == " ", j + 1 < chars.count, isHan(chars[j + 1]) {
                    j += 1
                } else {
                    break
                }
            }
            if !cur.isEmpty { out.append(Piece(text: cur, voice: .main, spoken: speakable(cur))); cur = "" }
            out.append(Piece(text: String(chars[i..<j]), voice: .other, spoken: true))
            i = j
        }
        if !cur.isEmpty { out.append(Piece(text: cur, voice: .main, spoken: speakable(cur))) }
        return out
    }

    /// Fragments with nothing to read (spaces, pause punctuation) are glued to a neighbour; neighbours of one voice join.
    private static func merged(_ pieces: [Piece], whole: String, punctuationAssigned: Bool = false) -> [LanguageRun] {
        var out: [Piece] = []
        for p in pieces {
            if var last = out.last, !p.spoken || (last.voice == p.voice && !last.endsInSpokenSymbol && !p.endsInSpokenSymbol) {
                last.text += p.text
                // 前导空格或停顿标点合入正文后，整段不能再作为空白附到下一语音。
                last.spoken = last.spoken || p.spoken
                if !p.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { last.endsInSpokenSymbol = p.endsInSpokenSymbol }
                out[out.count - 1] = last
            } else {
                out.append(p)
            }
        }
        if out.count > 1, !out[0].spoken {
            let head = out.removeFirst()
            out[0].text = head.text + out[0].text
        }
        // 旧双语分段尚未分配前导标点。新路径已将左引号等归入后文。
        if !punctuationAssigned {
            for i in out.indices.dropFirst() {
                let lead = out[i].text.prefix { $0.isWhitespace || isPausePunct($0) }
                guard !lead.isEmpty, lead.count < out[i].text.count else { continue }
                let next = out[i].text[lead.endIndex]
                guard next.isLetter || next.isNumber else { continue }
                out[i - 1].text += lead
                if lead.contains(where: { !$0.isWhitespace }) { out[i - 1].endsInSpokenSymbol = false }
                out[i].text.removeFirst(lead.count)
            }
        }
        return out.isEmpty ? [LanguageRun(whole, .main)] : out.map { LanguageRun($0.text, $0.voice, endsInSpokenSymbol: $0.endsInSpokenSymbol) }
    }
}

/// 默认只提供最常用的中英日例句，其余语言由用户输入。
public enum VoiceSamples {
    public static func text(for language: String) -> String {
        switch LanguageRuns.languageGroup(language) {
        case "zh": return "你好，这是我的声音。编号 1234。"
        case "en": return "Hello, this is my voice. Number 1234."
        case "ja": return "こんにちは、これは私の声です。番号は1234です。"
        default: return ""
        }
    }
    /// 校准使用完整句子；保持原中英样本，为日语和韩语声音提供对应语言。
    public static func calibrationText(for language: String) -> String {
        switch LanguageRuns.languageGroup(language) {
        case "zh": return "今天天气很好，我们一起去公园散步，然后回家吃饭。"
        case "ja": return "今日は天気がいいので、友達と公園を散歩してから、家に帰って夕食を食べます。"
        case "ko": return "오늘은 날씨가 좋아서 친구와 공원을 산책한 다음 집에 돌아와 저녁을 먹습니다."
        default: return "The quick brown fox jumps over the lazy dog, then runs back home for dinner."
        }
    }

    public static let mixed = "请打开 Finder 窗口，输入编号 1234，然后按 Return 确认。Hello, this is a voice test. 今日は晴れです。番号は5678です。"
}
