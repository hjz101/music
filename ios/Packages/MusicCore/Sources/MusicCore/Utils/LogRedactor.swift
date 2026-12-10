import Foundation

public enum LogRedactor {
    private static let sensitiveHeaderNames: Set<String> = [
        "x-api-key",
        "x-request-key",
        "authorization",
        "cookie",
        "set-cookie",
        "x-auth-token"
    ]

    private static let patterns: [(NSRegularExpression, String)] = {
        let specs: [(String, String)] = [
            (#"((?:[?&\s]|^)(?:key|apiKey|api_key|vkey|token|sign|mask|password|passwd)=)[^&\s"'}\]]*"#, "$1<redacted>"),
            (#"([?&]p=)[^&\s"'}\]]*"#, "$1<redacted>"),
            (#"((?:X-API-Key|X-Request-Key|Authorization|Cookie)\s*[:=]\s*(?:Bearer\s+)?)[^\s,"'}\]]+"#, "$1<redacted>"),
            (#"CERU_KEY-[A-Za-z0-9-]+"#, "<redacted>")
        ]
        return specs.compactMap { pattern, template in
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
                return nil
            }
            return (regex, template)
        }
    }()

    public static func redact(_ text: String) -> String {
        var result = text
        for (regex, template) in patterns {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: template)
        }
        return result
    }

    public static func redactHeaders(_ headers: [String: String]) -> [String: String] {
        var sanitized: [String: String] = [:]
        for (key, value) in headers {
            if sensitiveHeaderNames.contains(key.lowercased()) {
                sanitized[key] = "<redacted>"
            } else {
                sanitized[key] = redact(value)
            }
        }
        return sanitized
    }
}
