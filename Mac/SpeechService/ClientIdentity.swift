import Foundation
import Security

/// 只信任当前 App 包中主程序及语音扩展的代码要求；开发签名与正式签名共用检查逻辑。
enum ClientIdentity {
    static let appURL: URL = {
        var path = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        while path.path != "/" && path.pathExtension != "app" { path.deleteLastPathComponent() }
        return path
    }()

    static func authorize(_ connection: NSXPCConnection) -> Bool? {
        guard connection.effectiveUserIdentifier == getuid() else { return nil }
        var guest: SecCode?
        let attributes = [kSecGuestAttributePid: NSNumber(value: connection.processIdentifier)] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &guest) == errSecSuccess, let guest else { return nil }
        let candidates: [(URL, Bool)] = [(appURL, true), (appURL.appendingPathComponent("Contents/PlugIns/VoAssistMacVoice.appex"), false)]
        for (url, manages) in candidates {
            var code: SecStaticCode?, requirement: SecRequirement?
            guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
                  SecCodeCopyDesignatedRequirement(code, [], &requirement) == errSecSuccess, let requirement else { continue }
            if SecCodeCheckValidity(guest, [], requirement) == errSecSuccess { return manages }
        }
        return nil
    }
}
