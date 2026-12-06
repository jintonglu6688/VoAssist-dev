import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// A shared file of schemes and rules (declared in the app's Info.plist).
    static let voassist = UTType(exportedAs: "com.zdyi.voassist.share")
}

/// What the "分享与导入" section exports.
enum ExportKind: String, CaseIterable, Identifiable {
    case all = "方案和规则"
    case schemes = "只导出方案"
    case rules = "只导出规则"
    var id: String { rawValue }
    var fileName: String {
        switch self {
        case .all: return "旁白助手方案和规则"
        case .rules: return "旁白助手规则"
        case .schemes: return "旁白助手方案"
        }
    }
}

/// A share file, written when the share sheet asks for it.
struct ShareFile: Transferable {
    let text: String
    let name: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .voassist) { file in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(file.name).appendingPathExtension("voassist")
            try Data(file.text.utf8).write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}

/// The diagnostic log as a text file (see `AppModel.diagnosticText`), put together when the share sheet asks for it.
struct DiagnosticFile: Transferable {
    let contents: () async throws -> String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .plainText) { file in
            let text = try await file.contents()
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyyMMdd-HHmm"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("旁白助手日志-\(f.string(from: Date())).txt")
            try Data(text.utf8).write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}
