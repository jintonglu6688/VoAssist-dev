import Foundation

/// Language names and order for the voice pickers: the common ones first, the rest by name.
enum Languages {
    /// Shown first, in this order, when the phone has voices for them.
    static let common = ["zh-CN", "zh-TW", "yue-HK", "zh-HK", "en-US", "en-GB"]

    static func name(_ code: String) -> String {
        switch code {
        case "zh-CN": return L10n.text("简体中文 · 普通话")
        case "zh-TW": return L10n.text("繁体中文 · 台湾")
        case "yue-HK", "zh-HK": return L10n.text("繁体中文 · 粤语（香港）")
        case "en-US": return L10n.text("英语（美国）")
        case "en-GB": return L10n.text("英语（英国）")
        default: return L10n.locale.localizedString(forIdentifier: code) ?? code
        }
    }

    /// (common, others) among `codes`.
    static func split(_ codes: [String]) -> ([String], [String]) {
        let set = Set(codes)
        let first = common.filter(set.contains)
        let rest = codes.filter { !common.contains($0) }.sorted { name($0).localizedStandardCompare(name($1)) == .orderedAscending }
        return (first, rest)
    }
}
