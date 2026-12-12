import Foundation

struct SpeechCatalog: Codable {
    var voices: [VoiceEntry]
    var nativeIDs: Set<String>
    var scriptIDs: Set<String>
    var warning: String?
    var revision = UUID()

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

