import Foundation

/// 菜单中的同名声音保留精确标识的区别，不推测变体的音质或年代。
public enum VoiceDisplayNames {
    public static func labels(for voices: [VoiceEntry]) -> [String: String] {
        struct Key: Hashable { let language: String; let name: String }
        let groups = Dictionary(grouping: voices) { Key(language: $0.lang, name: $0.name) }
        var result: [String: String] = [:]
        for group in groups.values {
            let unique = Dictionary(group.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                .values.sorted { $0.id < $1.id }
            guard unique.count > 1 else {
                if let voice = unique.first { result[voice.id] = voice.name }
                continue
            }
            let tokens = unique.map { $0.id.components(separatedBy: CharacterSet(charactersIn: "._")) }
            var prefix = 0
            while tokens.allSatisfy({ $0.count > prefix && $0[prefix] == tokens[0][prefix] }) { prefix += 1 }
            var suffix = 0
            while tokens.allSatisfy({ $0.count > prefix + suffix && $0[$0.count - 1 - suffix] == tokens[0][tokens[0].count - 1 - suffix] }) { suffix += 1 }
            let variants = tokens.map { $0[prefix..<($0.count - suffix)].joined(separator: ".") }
            let canShorten = variants.allSatisfy { !$0.isEmpty } && Set(variants).count == unique.count
            for (index, voice) in unique.enumerated() {
                result[voice.id] = "\(voice.name)（\(canShorten ? variants[index] : voice.id)）"
            }
        }
        return result
    }
}
