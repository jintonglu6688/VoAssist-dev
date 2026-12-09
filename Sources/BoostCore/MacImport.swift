#if os(macOS)
import Foundation

extension ShareBundle {
    /// Existing iPhone releases refer to Apple's built-in voices by their super-compact IDs.
    func portableText() -> String {
        func portable(_ entry: VoiceEntry) -> VoiceEntry {
            var copy = entry
            if entry.id.hasPrefix("com.apple.voice.compact.") {
                copy.id = "com.apple.voice.super-compact." + entry.id.dropFirst("com.apple.voice.compact.".count)
            }
            return copy
        }
        var bundle = self
        bundle.schemes = schemes?.map { source in
            var scheme = source
            scheme.main = portable(source.main)
            scheme.secondary = source.secondary.map(portable)
            scheme.third = source.third.map(portable)
            return scheme
        }
        return bundle.text()
    }

    /// Keep the user's local schemes and map the iPhone's built-in voice IDs to voices the Mac extension can use.
    func importOnMac(voices: [VoiceEntry]) throws -> (merged: Merged, missing: [String]) {
        let oldSchemes = schemes == nil ? [] : VoiceScheme.loadIfOpen()
        let oldRules = rules == nil ? [] : RuleBook.loadRulesIfOpen()
        guard let oldSchemes else { throw VoiceScheme.EditError.unreadable }
        guard let oldRules else { throw RuleBook.EditError.changed }

        var missing = Set<String>()
        func local(_ entry: VoiceEntry) -> VoiceEntry {
            let compact = entry.id.replacingOccurrences(of: "com.apple.voice.super-compact.", with: "com.apple.voice.compact.")
            if let match = voices.first(where: { $0.id == entry.id }) ?? voices.first(where: { $0.id == compact }) { return match }
            missing.insert(entry.name)
            return entry
        }
        var bundle = self
        bundle.schemes = schemes?.filter { VoiceEntry.isWrappable($0.main.id) }.map { original in
            var scheme = original.clamped()
            scheme.main = local(original.main)
            scheme.secondary = scheme.secondary.map(local)
            scheme.third = scheme.third.map(local)
            scheme.name = scheme.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if scheme.name.isEmpty { scheme.name = scheme.main.name }
            scheme.secondaryGainDB = nil
            scheme.thirdGainDB = nil
            return scheme
        }
        let merged = bundle.merged(into: oldSchemes, rules: oldRules)
        // Rules deduplicate on retry. Publish new voice IDs only after the rules they use are ready.
        if merged.addedRules > 0 { try RuleBook.save(merged.rules, replacing: oldRules) }
        if merged.addedSchemes > 0 && !VoiceScheme.save(merged.schemes) {
            if merged.addedRules > 0 { try RuleBook.save(oldRules, replacing: merged.rules) }
            throw VoiceScheme.EditError.writeFailed
        }
        return (merged, missing.sorted())
    }
}
#endif
