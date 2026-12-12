import Foundation

/// 界面文案使用系统选择的 Bundle 语言；插值内容保持原样，不作为翻译键。
public enum L10n {
    public struct Message: ExpressibleByStringLiteral, ExpressibleByStringInterpolation {
        let key: String
        let arguments: [String]
        public init(stringLiteral value: String) { key = value; arguments = [] }
        public init(stringInterpolation: StringInterpolation) {
            key = stringInterpolation.key
            arguments = stringInterpolation.arguments
        }
        public struct StringInterpolation: StringInterpolationProtocol {
            var key = ""
            var arguments: [String] = []
            public init(literalCapacity: Int, interpolationCount: Int) {
                key.reserveCapacity(literalCapacity)
                arguments.reserveCapacity(interpolationCount)
            }
            public mutating func appendLiteral(_ literal: String) { key += literal }
            public mutating func appendInterpolation<T>(_ value: T) {
                key += "{\(arguments.count)}"
                arguments.append(String(describing: value))
            }
        }
    }

    /// 内嵌服务共用宿主 App 的资源，避免复制翻译表。
    public static let resourceBundle: Bundle = {
        #if os(macOS)
        var url = Bundle.main.bundleURL
        while url.path != "/" {
            if url.pathExtension == "app", let app = Bundle(url: url),
               app.path(forResource: "Localizable", ofType: "strings") != nil { return app }
            url.deleteLastPathComponent()
        }
        #endif
        return .main
    }()

    public static func lookup(_ key: String, bundle: Bundle = resourceBundle) -> String {
        bundle.localizedString(forKey: key, value: key, table: "Localizable")
    }

    private static let placeholder = try! NSRegularExpression(pattern: #"\{(\d+)\}"#)

    public static func text(_ message: Message, bundle: Bundle = resourceBundle) -> String {
        let template = lookup(message.key, bundle: bundle)
        // 一次性替换模板，避免用户名称中的 {0}、% 或反斜杠被再次解释。
        let source = template as NSString
        var result = ""
        var offset = 0
        for match in placeholder.matches(in: template, range: NSRange(location: 0, length: source.length)) {
            result += source.substring(with: NSRange(location: offset, length: match.range.location - offset))
            let index = Int(source.substring(with: match.range(at: 1)))!
            result += message.arguments.indices.contains(index) ? message.arguments[index] : source.substring(with: match.range)
            offset = NSMaxRange(match.range)
        }
        result += source.substring(from: offset)
        return result
    }

    public static var locale: Locale {
        Locale(identifier: resourceBundle.preferredLocalizations.first ?? "zh-Hans")
    }
}
