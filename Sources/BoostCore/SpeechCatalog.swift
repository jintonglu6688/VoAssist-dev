import Foundation

struct SpeechCatalog: Codable {
    var voices: [VoiceEntry]
    var nativeIDs: Set<String>
    var scriptIDs: Set<String>
    var warning: String?
    var revision = UUID()

    /// 仅首次加载新方案时补齐默认语音。刷新只更新同一标识的名称，保留用户关闭的副语音。
    func updateNewDraft(_ draft: inout VoiceScheme, initial: Bool) {
        func match(_ entry: VoiceEntry) -> VoiceEntry? { voices.first { $0.id == entry.id } }
        if let main = match(draft.main) {
            draft.main = main
        } else if initial {
            draft.main = voices.first { LanguageRuns.isChinese($0.lang) } ?? voices.first ?? draft.main
        }
        if let secondary = draft.secondary {
            let language = LanguageRuns.languageGroup(draft.main.lang)
            if initial {
                let candidates = voices.filter { LanguageRuns.languageGroup($0.lang) != language }
                draft.secondary = candidates.first { $0.id == secondary.id } ?? candidates.first
            } else {
                draft.secondary = match(secondary) ?? secondary
            }
        }
        if let third = draft.third { draft.third = match(third) ?? third }
    }

    static func select(native: [VoiceEntry], script: [VoiceEntry], warning: String? = nil) -> SpeechCatalog {
        // 优先保留较完整枚举的元数据，同时补齐另一边独有的声音。
        let source = script.count >= native.count ? script + native : native + script
        // 以 identifier 去重；同名不同 identifier 必须保留。
        var seen = Set<String>()
        let voices = source.filter { VoiceEntry.isWrappable($0.id) && seen.insert($0.id).inserted }
            .sorted { ($0.lang, $0.name, $0.id) < ($1.lang, $1.name, $1.id) }
        return SpeechCatalog(voices: voices, nativeIDs: Set(native.map(\.id)), scriptIDs: Set(script.map(\.id)), warning: warning)
    }
}
