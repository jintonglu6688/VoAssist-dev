import Foundation

/// 系统中的一个语音方案。macOS 支持主语音及两个可选附加语音，按语言大类匹配。
public struct VoiceScheme: Codable, Identifiable, Equatable, Hashable {
    /// Stable: VoiceOver remembers the voice by it, so renaming or re-tuning a scheme keeps it selected.
    public var id = UUID()
    /// Shown as is in the system's voice list (under our app's group).
    public var name: String
    public var main: VoiceEntry
    /// 可选副语音；macOS 按声音实际语言匹配。
    public var secondary: VoiceEntry?
    public var third: VoiceEntry?
    public var thirdBoost: Double?
    public var thirdRate = 1.0
    public var thirdGainDB: Double?
    /// Playback multiplier on top of VoiceOver's rate, applied by Sonic.
    public var boost = 1.0
    public static let defaultChineseThreshold = 20
    public var chineseThresholdPercent = VoiceScheme.defaultChineseThreshold
    public var effectiveChineseThresholdPercent: Int { min(50, max(0, chineseThresholdPercent)) }
    /// 本方案无标点换声音的衔接时间，播放时长 0–100 ms，不随语速缩短；旧方案默认 30 ms。
    public var switchPauseMs = 30
    public var effectiveSwitchPauseMs: Int { min(100, max(0, switchPauseMs)) }
    /// Independent playback multiplier of the Mac secondary voice. Older schemes used `boost` for both voices.
    public var secondaryBoost: Double?
    /// The secondary voice's speed relative to the main one, 0.5...2.
    public var secondaryRate = 1.0
    /// Match the secondary voice's loudness to the main one's (on unless the user turns it off).
    public var balanceVolume = true
    /// The gain (dB) that does it, measured by the app; nil = not measured yet (no change).
    public var secondaryGainDB: Double?
    /// Apply the (global) reading rules.
    public var useRules = true
    /// How numbers are read (see `NumberReading`).
    public var numbers = NumberReading.system

    #if os(macOS)
    public static let boostRange = 0.5...6.0
    #else
    public static let boostRange = 1.0...6.0
    #endif
    public static let secondaryRateRange = 0.5...2.0
    public static let maxBalanceDB = 12.0

    public init(id: UUID = UUID(), name: String, main: VoiceEntry, secondary: VoiceEntry?, third: VoiceEntry? = nil) {
        self.id = id
        self.name = name
        self.main = main
        self.secondary = secondary
        self.third = third
    }

    enum CodingKeys: String, CodingKey { case id, name, main, secondary, third, thirdBoost, thirdRate, thirdGainDB, boost, secondaryBoost, secondaryRate, balanceVolume, secondaryGainDB, useRules, numbers, switchPauseMs, chineseThresholdPercent }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        main = try c.decode(VoiceEntry.self, forKey: .main)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? main.name
        secondary = try c.decodeIfPresent(VoiceEntry.self, forKey: .secondary)
        third = try c.decodeIfPresent(VoiceEntry.self, forKey: .third)
        thirdBoost = try c.decodeIfPresent(Double.self, forKey: .thirdBoost)
        thirdRate = try c.decodeIfPresent(Double.self, forKey: .thirdRate) ?? 1
        thirdGainDB = try c.decodeIfPresent(Double.self, forKey: .thirdGainDB)
        boost = try c.decodeIfPresent(Double.self, forKey: .boost) ?? 1
        chineseThresholdPercent = min(50, max(0, (try? c.decode(Int.self, forKey: .chineseThresholdPercent)) ?? Self.defaultChineseThreshold))
        switchPauseMs = min(100, max(0, (try? c.decodeIfPresent(Int.self, forKey: .switchPauseMs)) ?? 30))
        secondaryBoost = try c.decodeIfPresent(Double.self, forKey: .secondaryBoost)
        secondaryRate = try c.decodeIfPresent(Double.self, forKey: .secondaryRate) ?? 1
        balanceVolume = try c.decodeIfPresent(Bool.self, forKey: .balanceVolume) ?? true
        secondaryGainDB = try c.decodeIfPresent(Double.self, forKey: .secondaryGainDB)
        useRules = try c.decodeIfPresent(Bool.self, forKey: .useRules) ?? true
        // a reading a later version added is not a broken scheme
        numbers = (try? c.decodeIfPresent(String.self, forKey: .numbers)).flatMap(NumberReading.init(rawValue:)) ?? .system
    }

    public func entry(for role: RunVoice) -> VoiceEntry? {
        switch role { case .main: return main; case .other: return secondary; case .third: return third }
    }

    public func role(forLanguage language: String?, fallbackLanguage: String? = nil) -> RunVoice {
        func match(_ language: String?) -> RunVoice? {
            guard let language else { return nil }
            return RunVoice.allCases.first { role in
                entry(for: role).map { LanguageRuns.languageGroup($0.lang) == LanguageRuns.languageGroup(language) } ?? false
            }
        }
        return match(language) ?? match(fallbackLanguage) ?? .main
    }

    /// 按主语音、副语音 1、副语音 2 的顺序保留每种语言的首个语音。
    public var duplicateVoiceRoles: [RunVoice] {
        var used = Set<String>()
        return RunVoice.allCases.filter { role in
            guard let voice = entry(for: role) else { return false }
            return !used.insert(LanguageRuns.languageGroup(voice.lang)).inserted
        }
    }

    public var hasDuplicateLanguages: Bool { !duplicateVoiceRoles.isEmpty }

    #if os(macOS)
    /// 选择新主声音时先查询冲突，确认前不改动草稿或实时试用。
    public func mainVoiceConflicts(with voice: VoiceEntry) -> [RunVoice] {
        let language = LanguageRuns.languageGroup(voice.lang)
        return [RunVoice.other, .third].filter { role in
            entry(for: role).map { LanguageRuns.languageGroup($0.lang) == language } ?? false
        }
    }

    /// 只在用户确认后替换主声音；保留其他语言和方案参数，重新测量音量平衡。
    public func replacingMain(with voice: VoiceEntry) -> VoiceScheme {
        guard voice != main else { return self }
        var updated = self
        updated.main = voice
        for role in mainVoiceConflicts(with: voice) {
            if role == .other { updated.secondary = nil }
            if role == .third { updated.third = nil }
        }
        updated.secondaryGainDB = nil
        updated.thirdGainDB = nil
        return updated
    }
    #endif

    public func relativeRate(for role: RunVoice) -> Double {
        role == .other ? secondaryRate : role == .third ? thirdRate : 1
    }

    public func gain(for role: RunVoice) -> Float {
        guard role != .main, balanceVolume, let db = role == .other ? secondaryGainDB : thirdGainDB else { return 1 }
        return Float(pow(10, min(max(db, -Self.maxBalanceDB), Self.maxBalanceDB) / 20))
    }

    public func runs(_ text: String, rules: RuleBook, detect: ((LanguageRuns.TextPart) -> String?)? = nil) -> [LanguageRun] {
        #if os(macOS)
        // 先分配数字，再转换读法，防止转成英文单词的数字被分给副声音。
        let corrected = useRules ? rules.apply(text) : text
        return LanguageRuns.split(corrected, scheme: self, detect: detect).map {
            LanguageRun(Numbers.read($0.text, numbers, language: main.lang), $0.voice, endsInSpokenSymbol: $0.endsInSpokenSymbol)
        }
        #else
        return LanguageRuns.split(prepared(text, rules: rules), scheme: self)
        #endif
    }

    /// The language list the scheme appears in.
    public var language: String { main.lang }

    /// The languages the scheme is offered for: its main voice's; a Chinese one also for the other spoken Chinese ones
    /// VoiceOver keeps a voice for. VoiceOver reads text tagged with another of them (the status bar in the system's
    /// Mandarin, under a Cantonese scheme) with the voice chosen for that one, which can then be the same scheme. The
    /// system files a voice under its first language only, so the scheme is one voice per language
    /// (`providerIdentifier(for:)`).
    public var offeredLanguages: [String] {
        guard LanguageRuns.isChinese(language) else { return [language] }
        return [language] + VoiceScheme.chineseLanguages.filter { $0 != language }
    }
    static let chineseLanguages = ["zh-CN", "zh-TW", "yue-HK"]

    /// Whether the secondary voice reads Latin text (a Chinese main voice) or Chinese characters (any other).
    public static func secondaryReadsEnglish(main lang: String) -> Bool { LanguageRuns.isChinese(lang) }

    /// A piece of text as the scheme reads it, before it is split between the voices: the reading rules (if it uses
    /// them, so that they still see the digits), then the numbers written out (if it asks for that).
    public func prepared(_ text: String, rules: RuleBook) -> String {
        Numbers.read(useRules ? rules.apply(text) : text, numbers, language: main.lang)
    }

    /// Gain applied to the secondary voice's samples (1 = unchanged).
    public var secondaryGain: Float {
        guard balanceVolume, let db = secondaryGainDB else { return 1 }
        return Float(pow(10, min(max(db, -VoiceScheme.maxBalanceDB), VoiceScheme.maxBalanceDB) / 20))
    }

    /// Values from a file or an older version brought into range.
    public func clamped() -> VoiceScheme {
        var s = self
        s.switchPauseMs = effectiveSwitchPauseMs
        s.chineseThresholdPercent = effectiveChineseThresholdPercent
        s.boost = min(max(boost, VoiceScheme.boostRange.lowerBound), VoiceScheme.boostRange.upperBound)
        s.secondaryBoost = secondaryBoost.map { min(max($0, VoiceScheme.boostRange.lowerBound), VoiceScheme.boostRange.upperBound) }
        s.secondaryRate = min(max(secondaryRate, VoiceScheme.secondaryRateRange.lowerBound), VoiceScheme.secondaryRateRange.upperBound)
        // only Apple's own voices, for the secondary one too (a provider voice, ours above all, would call back into one)
        if let o = s.secondary, !VoiceEntry.isWrappable(o.id) { s.secondary = nil }
        s.thirdBoost = thirdBoost.map { min(max($0, Self.boostRange.lowerBound), Self.boostRange.upperBound) }
        s.thirdRate = min(max(thirdRate, Self.secondaryRateRange.lowerBound), Self.secondaryRateRange.upperBound)
        if let t = s.third, !VoiceEntry.isWrappable(t.id) { s.third = nil }
        #if os(macOS)
        var used = Set([LanguageRuns.languageGroup(s.main.lang)])
        if let v = s.secondary, !used.insert(LanguageRuns.languageGroup(v.lang)).inserted { s.secondary = nil }
        if let v = s.third, !used.insert(LanguageRuns.languageGroup(v.lang)).inserted { s.third = nil }
        #endif
        return s
    }

    // MARK: identifiers

    #if os(macOS)
    public static let providerPrefix = "com.zdyi.voassist.mac.s."
    #else
    public static let providerPrefix = "com.zdyi.voassist.s."
    #endif

    public var providerIdentifier: String { VoiceScheme.providerPrefix + id.uuidString }

    /// The scheme's voice in one of its `offeredLanguages`: in its own language the identifier it always had (so what
    /// VoiceOver has chosen stays), in another one with that language after it.
    public func providerIdentifier(for lang: String) -> String {
        lang == language ? providerIdentifier : providerIdentifier + "." + lang
    }

    /// The scheme behind one of its voices, whichever language it is in.
    public static func schemeID(fromProvider identifier: String) -> UUID? {
        guard identifier.hasPrefix(providerPrefix) else { return nil }
        return UUID(uuidString: String(identifier.dropFirst(providerPrefix.count).prefix(36)))
    }

    // MARK: defaults

    /// The default scheme has a fixed id, so the one the extension offers before the app first ran is the same voice
    /// VoiceOver keeps once the app has written its list. (Builds before 15 also had Samantha ...002 and 善怡 ...003;
    /// those ids stay unused.)
    public static let defaultTingting = VoiceScheme(id: UUID(uuidString: "5A1C0000-0000-4000-8000-000000000001")!, name: "婷婷+Samantha",
                                                    main: .tingting, secondary: .samantha)
    public static let defaults = [defaultTingting]

    // MARK: shared file

    static let file = "schemes.json"

    /// The app has never written its list (first launch): the defaults apply. An empty list is the user's choice.
    public static var neverSaved: Bool { !SharedStore.exists(file) }

    public static func load() -> [VoiceScheme] { loadIfOpen() ?? defaults }

    /// The saved list (the defaults if there is none); nil while there is one that cannot be read, as after a restart until
    /// the first unlock (see `SharedStore.write`).
    static func loadIfOpen() -> [VoiceScheme]? {
        guard let list = SharedStore.readList(VoiceScheme.self, file) else { return SharedStore.exists(file) ? nil : defaults }
        return list.filter { VoiceEntry.isWrappable($0.main.id) }.map { $0.clamped() }
    }

    @discardableResult
    public static func save(_ list: [VoiceScheme]) -> Bool { SharedStore.write(list, file) }

    enum EditError: String, LocalizedError {
        case unreadable = "无法读取共享方案，请重试。"
        case changed = "方案已变更，请关闭编辑窗口并重新打开。"
        case emptyName = "请输入方案名称。"
        case missingMainVoice = "请选择主语音。"
        case duplicateLanguage = "同一方案不能包含重复语言的声音（简繁中文和粤语视为同一种语言）。"
        case duplicateName = "已有同名方案，请换一个名称。"
        case writeFailed = "方案保存失败，请检查共享方案是否可写。"
        var errorDescription: String? { L10n.lookup(rawValue) }
    }

    /// Edit against the version shown in the window and preserve every other scheme in the shared file.
    static func store(_ draft: VoiceScheme, replacing original: VoiceScheme? = nil) throws -> [VoiceScheme] {
        try changeList { list in
            var scheme = draft
            guard VoiceEntry.isWrappable(scheme.main.id),
                  !scheme.main.lang.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw EditError.missingMainVoice
            }
            guard !scheme.hasDuplicateLanguages else { throw EditError.duplicateLanguage }
            scheme.name = scheme.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !scheme.name.isEmpty else { throw EditError.emptyName }
            guard !list.contains(where: { $0.id != original?.id && $0.name == scheme.name }) else { throw EditError.duplicateName }
            if let original {
                guard let index = list.firstIndex(where: { $0.matchesEditor(original) }), scheme.id == original.id else { throw EditError.changed }
                if scheme.main == original.main, scheme.secondary == original.secondary, scheme.secondaryGainDB == nil {
                    scheme.secondaryGainDB = list[index].secondaryGainDB
                }
                if scheme.main == original.main, scheme.third == original.third, scheme.thirdGainDB == nil {
                    scheme.thirdGainDB = list[index].thirdGainDB
                }
                list[index] = scheme
            } else {
                guard !list.contains(where: { $0.id == scheme.id }) else { throw EditError.changed }
                list.append(scheme)
            }
        }
    }

    static func remove(_ original: VoiceScheme) throws -> [VoiceScheme] {
        try changeList { list in
            guard let index = list.firstIndex(where: { $0.matchesEditor(original) }) else { throw EditError.changed }
            list.remove(at: index)
        }
    }

    // A background loudness measurement may finish while the editor is open.
    private func matchesEditor(_ original: VoiceScheme) -> Bool {
        var copy = self
        copy.secondaryGainDB = original.secondaryGainDB
        copy.thirdGainDB = original.thirdGainDB
        return copy == original
    }

    static func move(_ id: UUID, by offset: Int) throws -> [VoiceScheme] {
        try changeList { list in
            guard let index = list.firstIndex(where: { $0.id == id }), list.indices.contains(index + offset) else { throw EditError.changed }
            list.swapAt(index, index + offset)
        }
    }

    static func restoreDefaults() throws -> [VoiceScheme] {
        try changeList { list in
            for var scheme in defaults where !list.contains(where: { $0.id == scheme.id }) {
                let name = scheme.name
                var suffix = 2
                while list.contains(where: { $0.name == scheme.name }) {
                    scheme.name = "\(name)（\(suffix)）"
                    suffix += 1
                }
                list.append(scheme)
            }
        }
    }

    private static func changeList(_ change: (inout [VoiceScheme]) throws -> Void) throws -> [VoiceScheme] {
        guard var list = loadIfOpen() else { throw EditError.unreadable }
        try change(&list)
        guard save(list) else { throw EditError.writeFailed }
        return list
    }

    func boost(for voice: RunVoice) -> Double {
        voice == .other ? (secondaryBoost ?? boost) : voice == .third ? (thirdBoost ?? boost) : boost
    }

    static func saveBoost(_ value: Double, for id: UUID, voice: RunVoice = .main) -> Bool {
        guard boostRange.contains(value), var list = loadIfOpen(),
              let i = list.firstIndex(where: { $0.id == id }) else { return false }
        switch voice {
        case .main:
            if list[i].secondary != nil { list[i].secondaryBoost = list[i].boost(for: .other) }
            if list[i].third != nil { list[i].thirdBoost = list[i].boost(for: .third) }
            list[i].boost = value
        case .other:
            guard list[i].secondary != nil else { return false }
            list[i].secondaryBoost = value
        case .third:
            guard list[i].third != nil else { return false }
            list[i].thirdBoost = value
        }
        return save(list)
    }

    private static let lock = NSLock()
    private static var cache: (Date?, Bool, [VoiceScheme])?

    /// The list, re-read only when the file changed (the extension asks for every request). A file that cannot be read
    /// yet is not cached, or what stood in for it would stay until the next change (the boost was lost after a restart
    /// until the scheme was edited): the last list read, or the defaults, until the next request reads it.
    public static func shared() -> [VoiceScheme] {
        let date = SharedStore.modificationDate(file)
        let exists = SharedStore.exists(file)
        lock.lock(); defer { lock.unlock() }
        if let c = cache, c.0 == date, c.1 == exists { return c.2 }
        guard let list = loadIfOpen() else { return cache?.2 ?? defaults }
        cache = (date, exists, list)
        return list
    }
}

#if os(macOS)
/// A short lease lets VoiceOver try a draft without changing the published scheme, even if the editor crashes.
struct SchemeAudition: Codable {
    let owner: UUID
    let scheme: VoiceScheme
    let expires: Date
    private static let file = "scheme-audition.json"

    static func publish(_ scheme: VoiceScheme, owner: UUID) -> Bool {
        SharedStore.write(Self(owner: owner, scheme: scheme, expires: Date().addingTimeInterval(12)), file)
    }

    static func active(for saved: VoiceScheme, now: Date = Date()) -> VoiceScheme {
        guard let trial = SharedStore.read(Self.self, file), trial.expires > now,
              trial.scheme.id == saved.id, trial.scheme.language == saved.language,
              VoiceEntry.isWrappable(trial.scheme.main.id) else { return saved }
        return trial.scheme.clamped()
    }

    static func end(owner: UUID) {
        guard let item = SharedStore.read(Self.self, file), item.owner == owner,
              let dir = SharedStore.container else { return }
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(file))
    }
}
#endif

/// What is exported and shared between users: schemes and/or rules, as versioned JSON text (also the `.voassist` file).
public struct ShareBundle: Codable, Equatable {
    public var format = "voassist"
    public var version = 1
    public var schemes: [VoiceScheme]?
    public var rules: [ReadingRule]?

    public init(schemes: [VoiceScheme]?, rules: [ReadingRule]?) {
        self.schemes = schemes
        self.rules = rules
    }

    enum CodingKeys: String, CodingKey { case format, version, schemes, rules }

    /// Only `format` is required; a scheme or rule that cannot be read is left out, not the whole bundle.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decode(String.self, forKey: .format)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        schemes = try c.decodeIfPresent([Lossy<VoiceScheme>].self, forKey: .schemes)?.compactMap(\.value)
        rules = try c.decodeIfPresent([Lossy<ReadingRule>].self, forKey: .rules)?.compactMap(\.value)
    }

    public func text() -> String {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys]
        guard let d = try? e.encode(self) else { return "{}" }
        return String(decoding: d, as: UTF8.self)
    }

    /// A shared bundle, or a bare list of rules (what the first versions exported); nil if the text is neither.
    public static func parse(_ text: String) -> ShareBundle? {
        guard let d = text.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8) else { return nil }
        if let b = try? JSONDecoder().decode(ShareBundle.self, from: d), b.format == "voassist", b.schemes != nil || b.rules != nil {
            return b
        }
        if let rules = try? JSONDecoder().decode([ReadingRule].self, from: d) {
            return ShareBundle(schemes: nil, rules: rules)
        }
        return nil
    }

    public struct Merged: Equatable {
        public var schemes: [VoiceScheme]
        public var rules: [ReadingRule]
        public var addedSchemes: Int
        public var addedRules: Int
        public var skippedRules: Int
    }

    /// Adds this bundle to what the user has: every scheme as a new one (fresh id; a name already used in its language
    /// gets "（2）", "（3）" ...), every rule not already there (same find, replacement and options) at the end.
    public func merged(into schemes: [VoiceScheme], rules: [ReadingRule]) -> Merged {
        var outSchemes = schemes
        for var s in self.schemes ?? [] where VoiceEntry.isWrappable(s.main.id) {
            s.id = UUID()
            s = s.clamped()
            #if os(macOS)
            let taken = Set(outSchemes.map(\.name))
            #else
            let taken = Set(outSchemes.filter { $0.language == s.language }.map(\.name))
            #endif
            if taken.contains(s.name) {
                var n = 2
                while taken.contains("\(s.name)（\(n)）") { n += 1 }
                s.name = "\(s.name)（\(n)）"
            }
            outSchemes.append(s)
        }
        var outRules = rules
        var skipped = 0
        for var r in self.rules ?? [] {
            if outRules.contains(where: { $0.sameEffect(as: r) }) {
                skipped += 1
                continue
            }
            r.id = UUID()
            outRules.append(r)
        }
        return Merged(schemes: outSchemes, rules: outRules, addedSchemes: outSchemes.count - schemes.count,
                      addedRules: outRules.count - rules.count, skippedRules: skipped)
    }
}

extension ReadingRule {
    /// Same find, replacement and options (enabled state and note do not count).
    public func sameEffect(as o: ReadingRule) -> Bool {
        find == o.find && replace == o.replace && regex == o.regex && ignoreCase == o.ignoreCase && wholeWord == o.wholeWord
    }
}
