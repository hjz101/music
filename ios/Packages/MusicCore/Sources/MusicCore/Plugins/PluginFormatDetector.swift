import Foundation

public enum PluginError: Error, LocalizedError, Equatable, Sendable {
    case unsupportedCR3Format
    case invalidScript(String)
    case timeout
    case disallowedURLScheme(String)
    case executionFailed(String)
    case invalidResponse(String)
    case unsupportedCapability

    public var errorDescription: String? {
        switch self {
        case .unsupportedCR3Format:
            return "暂不支持 CeruMusic v3 (CR3 / ceru-js@1) 协议插件，请改导入同音源的 LX 或 QT 版本脚本。"
        case .invalidScript(let detail):
            return "插件脚本无效：\(detail)"
        case .timeout:
            return "插件执行超时（15 秒）"
        case .disallowedURLScheme(let scheme):
            return "已拦截非法的网络协议：\(scheme)"
        case .executionFailed(let detail):
            return "插件执行失败：\(detail)"
        case .invalidResponse(let detail):
            return "插件返回数据格式无效：\(detail)"
        case .unsupportedCapability:
            return "该插件不支持此能力"
        }
    }
}

public struct PluginLogEntry: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let level: String
    public let message: String

    public init(id: UUID = UUID(), timestamp: Date = Date(), level: String, message: String) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.message = message
    }
}

public enum PluginFormatDetector {
    public static func detect(code: String) throws -> PluginProtocolKind {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw PluginError.invalidScript("脚本内容为空")
        }

        // Reject CeruMusic v3 (ceru-js@1)
        if trimmed.contains("ceru-js@1")
            || (trimmed.contains("exports.manifest") && trimmed.contains("manifestVersion"))
            || trimmed.contains("__ceruRequire") {
            throw PluginError.unsupportedCR3Format
        }

        // LX Music custom source protocol
        if trimmed.contains("globalThis.lx")
            || trimmed.contains("globalThis['lx']")
            || trimmed.contains("globalThis[\"lx\"]")
            || (trimmed.contains("EVENT_NAMES") && trimmed.contains("musicUrl")) {
            return .lxMusic
        }

        // QT / MusicPlugin protocol (require MusicPlugin assignment, not just a customFetch helper name)
        if trimmed.contains("globalThis.MusicPlugin")
            || trimmed.contains("MusicPlugin =")
            || trimmed.contains("MusicPlugin=") {
            return .qtPlugin
        }

        // MusicFree CommonJS plugin protocol
        if trimmed.contains("module.exports") || trimmed.contains("exports.") || trimmed.contains("export default") {
            return .musicFree
        }

        throw PluginError.invalidScript("无法识别插件协议（支持 MusicFree / LX Music / QT）")
    }

    public static func parseJSDocHeader(code: String) -> [String: String] {
        var result: [String: String] = [:]
        let pattern = #"@(\w+)\s+([^\r\n*]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return result
        }
        // Only inspect leading header block (first 2048 chars)
        let prefix = String(code.prefix(2048))
        let nsPrefix = prefix as NSString
        let matches = regex.matches(in: prefix, options: [], range: NSRange(location: 0, length: nsPrefix.length))
        for match in matches where match.numberOfRanges >= 3 {
            let key = nsPrefix.substring(with: match.range(at: 1)).lowercased()
            let val = nsPrefix.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)
            if result[key] == nil, !val.isEmpty {
                result[key] = val
            }
        }
        return result
    }
}
