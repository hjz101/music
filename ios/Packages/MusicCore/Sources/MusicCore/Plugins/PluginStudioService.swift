import Foundation
import JavaScriptCore

// MARK: - HTTP Trace Models & Inspecting Bridge

public struct PluginHTTPTraceEntry: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let method: String
    public let urlString: String
    public let requestHeaders: [String: String]
    public let statusCode: Int?
    public let latencyMs: Int
    public let responseHeaders: [String: String]
    public let responseBodyPreview: String
    public let responseByteCount: Int
    public let errorDescription: String?

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        method: String,
        urlString: String,
        requestHeaders: [String: String] = [:],
        statusCode: Int? = nil,
        latencyMs: Int = 0,
        responseHeaders: [String: String] = [:],
        responseBodyPreview: String = "",
        responseByteCount: Int = 0,
        errorDescription: String? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.method = method
        self.urlString = urlString
        self.requestHeaders = requestHeaders
        self.statusCode = statusCode
        self.latencyMs = latencyMs
        self.responseHeaders = responseHeaders
        self.responseBodyPreview = responseBodyPreview
        self.responseByteCount = responseByteCount
        self.errorDescription = errorDescription
    }

    public var hostAndPath: String {
        guard let url = URL(string: urlString) else { return urlString }
        let host = url.host ?? ""
        let path = url.path.isEmpty ? "/" : url.path
        return host.isEmpty ? path : "\(host)\(path)"
    }

    public var curlCommand: String {
        var parts: [String] = ["curl", "-X", method]
        for key in requestHeaders.keys.sorted() {
            let value = requestHeaders[key] ?? ""
            parts.append("-H")
            parts.append("'\(Self.escapeSingleQuotes("\(key): \(value)"))'")
        }
        parts.append("'\(Self.escapeSingleQuotes(urlString))'")
        return parts.joined(separator: " ")
    }

    private static func escapeSingleQuotes(_ value: String) -> String {
        value.replacingOccurrences(of: "'", with: "'\\''")
    }
}

public final class InspectingHTTPBridgeClient: HTTPBridgeClient, @unchecked Sendable {
    public static let defaultMaxBodyPreviewBytes = 16 * 1024

    private static let extraSensitiveHeaderNames: Set<String> = [
        "authorization",
        "cookie",
        "x-api-key",
        "proxy-authorization",
        "set-cookie",
        "x-request-key",
        "x-auth-token"
    ]

    private let inner: any HTTPBridgeClient
    private let maxEntries: Int
    private let maxBodyPreviewBytes: Int
    private let lock = NSLock()
    private var entries: [PluginHTTPTraceEntry] = []

    public init(
        inner: any HTTPBridgeClient = URLSessionHTTPBridgeClient(),
        maxEntries: Int = 200,
        maxBodyPreviewBytes: Int = InspectingHTTPBridgeClient.defaultMaxBodyPreviewBytes
    ) {
        self.inner = inner
        self.maxEntries = max(1, maxEntries)
        self.maxBodyPreviewBytes = max(256, maxBodyPreviewBytes)
    }

    public func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse {
        let timestamp = Date()
        let start = ContinuousClock.now
        let redactedURL = LogRedactor.redact(request.url.absoluteString)
        let redactedReqHeaders = Self.sanitizeHeaders(request.headers)

        do {
            let response = try await inner.send(request)
            let latencyMs = Self.elapsedMilliseconds(since: start)
            let redactedRespHeaders = Self.sanitizeHeaders(response.headers)
            let preview = Self.makeBodyPreview(from: response.body, byteCount: response.bodyData.count, limitBytes: maxBodyPreviewBytes)

            append(
                PluginHTTPTraceEntry(
                    timestamp: timestamp,
                    method: request.method.uppercased(),
                    urlString: redactedURL,
                    requestHeaders: redactedReqHeaders,
                    statusCode: response.statusCode,
                    latencyMs: latencyMs,
                    responseHeaders: redactedRespHeaders,
                    responseBodyPreview: preview,
                    responseByteCount: response.bodyData.count,
                    errorDescription: nil
                )
            )
            return response
        } catch {
            let latencyMs = Self.elapsedMilliseconds(since: start)
            append(
                PluginHTTPTraceEntry(
                    timestamp: timestamp,
                    method: request.method.uppercased(),
                    urlString: redactedURL,
                    requestHeaders: redactedReqHeaders,
                    statusCode: nil,
                    latencyMs: latencyMs,
                    responseHeaders: [:],
                    responseBodyPreview: "",
                    responseByteCount: 0,
                    errorDescription: LogRedactor.redact(error.localizedDescription)
                )
            )
            throw error
        }
    }

    public func snapshotTraces() -> [PluginHTTPTraceEntry] {
        lock.withLock { entries }
    }

    public func clearTraces() {
        lock.withLock { entries.removeAll() }
    }

    public func traces(afterCount previousCount: Int) -> [PluginHTTPTraceEntry] {
        lock.withLock {
            guard previousCount >= 0, previousCount < entries.count else {
                return previousCount <= 0 ? entries : []
            }
            return Array(entries[previousCount...])
        }
    }

    private func append(_ entry: PluginHTTPTraceEntry) {
        lock.withLock {
            entries.append(entry)
            if entries.count > maxEntries {
                entries.removeFirst(entries.count - maxEntries)
            }
        }
    }

    private static func sanitizeHeaders(_ headers: [String: String]) -> [String: String] {
        var sanitized = LogRedactor.redactHeaders(headers)
        for key in headers.keys where extraSensitiveHeaderNames.contains(key.lowercased()) {
            sanitized[key] = "<redacted>"
        }
        return sanitized
    }

    private static func makeBodyPreview(from body: String, byteCount: Int, limitBytes: Int) -> String {
        guard !body.isEmpty else { return "" }
        let utf8 = body.utf8
        if utf8.count <= limitBytes {
            return LogRedactor.redact(body)
        }
        let prefixEnd = utf8.index(utf8.startIndex, offsetBy: limitBytes, limitedBy: utf8.endIndex) ?? utf8.endIndex
        let truncated = String(decoding: utf8[..<prefixEnd], as: UTF8.self)
        let redacted = LogRedactor.redact(truncated)
        return "\(redacted)\n… [已截断，原始共 \(byteCount) 字节]"
    }

    private static func elapsedMilliseconds(since start: ContinuousClock.Instant) -> Int {
        let duration = start.duration(to: .now)
        let seconds = Double(duration.components.seconds)
        let attoseconds = Double(duration.components.attoseconds) / 1e18
        return max(0, Int(((seconds + attoseconds) * 1000.0).rounded()))
    }
}

// MARK: - Protocol Validator

public enum PluginValidationSeverity: String, Codable, Hashable, Sendable {
    case error
    case warning
    case info
}

public struct PluginValidationDiagnostic: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let severity: PluginValidationSeverity
    public let code: String
    public let message: String
    public let line: Int?

    public init(
        id: UUID = UUID(),
        severity: PluginValidationSeverity,
        code: String,
        message: String,
        line: Int? = nil
    ) {
        self.id = id
        self.severity = severity
        self.code = code
        self.message = message
        self.line = line
    }
}

public struct PluginValidationReport: Equatable, Sendable {
    public let detectedFormat: PluginProtocolKind?
    public let pluginName: String?
    public let version: String?
    public let author: String?
    public let declaredCapabilities: [String]
    public let diagnostics: [PluginValidationDiagnostic]
    public let isInstallable: Bool

    public init(
        detectedFormat: PluginProtocolKind?,
        pluginName: String?,
        version: String?,
        author: String? = nil,
        declaredCapabilities: [String] = [],
        diagnostics: [PluginValidationDiagnostic],
        isInstallable: Bool
    ) {
        self.detectedFormat = detectedFormat
        self.pluginName = pluginName
        self.version = version
        self.author = author
        self.declaredCapabilities = declaredCapabilities
        self.diagnostics = diagnostics
        self.isInstallable = isInstallable
    }

    public var errorCount: Int {
        diagnostics.filter { $0.severity == .error }.count
    }

    public var warningCount: Int {
        diagnostics.filter { $0.severity == .warning }.count
    }
}

public enum PluginProtocolValidator {
    public static func validate(script: String) -> PluginValidationReport {
        let trimmed = script.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return PluginValidationReport(
                detectedFormat: nil,
                pluginName: nil,
                version: nil,
                diagnostics: [
                    PluginValidationDiagnostic(
                        severity: .error,
                        code: "EMPTY_SCRIPT",
                        message: "脚本内容为空，请输入插件代码或加载模板。"
                    )
                ],
                isInstallable: false
            )
        }

        var diagnostics: [PluginValidationDiagnostic] = []
        var detectedFormat: PluginProtocolKind?
        var pluginName: String?
        var version: String?
        var author: String?
        var capabilities: [String] = []

        // 1. Format detection
        do {
            detectedFormat = try PluginFormatDetector.detect(code: script)
        } catch {
            diagnostics.append(
                PluginValidationDiagnostic(
                    severity: .error,
                    code: "UNKNOWN_FORMAT",
                    message: error.localizedDescription
                )
            )
        }

        // 2. JS syntax check via JavaScriptCore (parses without executing side effects)
        let syntaxError = checkSyntax(script: script)
        if let syntaxError {
            diagnostics.append(
                PluginValidationDiagnostic(
                    severity: .error,
                    code: "JS_SYNTAX_ERROR",
                    message: syntaxError.message,
                    line: syntaxError.line
                )
            )
        }

        // 3. Format-specific metadata & handler validation
        if let format = detectedFormat {
            switch format {
            case .musicFree:
                validateMusicFree(
                    script: script,
                    syntaxValid: syntaxError == nil,
                    pluginName: &pluginName,
                    version: &version,
                    author: &author,
                    capabilities: &capabilities,
                    diagnostics: &diagnostics
                )
            case .lxMusic:
                validateLXMusic(
                    script: script,
                    pluginName: &pluginName,
                    version: &version,
                    author: &author,
                    capabilities: &capabilities,
                    diagnostics: &diagnostics
                )
            case .qtPlugin:
                validateQTPlugin(
                    script: script,
                    syntaxValid: syntaxError == nil,
                    pluginName: &pluginName,
                    version: &version,
                    capabilities: &capabilities,
                    diagnostics: &diagnostics
                )
            case .cr3:
                validateCR3(
                    script: script,
                    pluginName: &pluginName,
                    version: &version,
                    capabilities: &capabilities,
                    diagnostics: &diagnostics
                )
            }
        }

        // 4. Static security & runtime compatibility lint checks
        runStaticSecurityAndPortabilityChecks(script: script, diagnostics: &diagnostics)

        let hasErrors = diagnostics.contains { $0.severity == .error }
        let isInstallable = detectedFormat != nil && !hasErrors

        return PluginValidationReport(
            detectedFormat: detectedFormat,
            pluginName: pluginName,
            version: version,
            author: author,
            declaredCapabilities: capabilities,
            diagnostics: diagnostics,
            isInstallable: isInstallable
        )
    }

    // MARK: - Syntax Check

    private struct SyntaxFailure {
        let message: String
        let line: Int?
    }

    private static func checkSyntax(script: String) -> SyntaxFailure? {
        guard let vm = JSVirtualMachine(), let ctx = JSContext(virtualMachine: vm) else {
            return nil
        }
        // Wrap in a parenthesized function expression so JSC parses the full CJS body
        // without executing any statements, while preserving exact line offsets (+1 for wrapper header).
        let wrapped = "(function(exports, require, module, env) {\n\(script)\n})"
        ctx.exception = nil
        _ = ctx.evaluateScript(wrapped, withSourceURL: URL(string: "plugin-studio:///draft.js"))
        guard let ex = ctx.exception else { return nil }

        let rawMessage = LogRedactor.redact(ex.toString() ?? "JavaScript 语法错误")
        let rawLineValue = ex.objectForKeyedSubscript("line")
        let totalLines = max(1, script.components(separatedBy: .newlines).count)
        let parsedLine: Int?
        if let rawLineValue, rawLineValue.isNumber {
            let lineInt = Int(rawLineValue.toInt32()) - 1
            parsedLine = min(max(1, lineInt), totalLines)
        } else {
            parsedLine = nil
        }
        ctx.exception = nil
        return SyntaxFailure(message: rawMessage, line: parsedLine)
    }

    // MARK: - Protocol Validators

    private static func validateMusicFree(
        script: String,
        syntaxValid: Bool,
        pluginName: inout String?,
        version: inout String?,
        author: inout String?,
        capabilities: inout [String],
        diagnostics: inout [PluginValidationDiagnostic]
    ) {
        let codeWithoutComments = stripJSComments(from: script)

        if codeWithoutComments.contains("export default")
            && !codeWithoutComments.contains("module.exports")
            && !codeWithoutComments.contains("exports.") {
            diagnostics.append(
                PluginValidationDiagnostic(
                    severity: .error,
                    code: "MF_ESM_NOT_SUPPORTED",
                    message: "MusicFree 运行时使用 CommonJS，请将 `export default` 改为 `module.exports = { ... }`。",
                    line: firstMatchingLine(in: script, substring: "export default")
                )
            )
        }

        if syntaxValid {
            do {
                let ctx = try JSPluginContext(
                    label: "validator.mf",
                    httpClient: ValidatorNoopHTTPBridgeClient(),
                    timeoutSeconds: 3
                )
                try ctx.loadBootstrap(named: "bootstrap-musicfree")
                let metaJson = try ctx.callFunctionSync("__loadMusicFreePlugin", arguments: [script])
                if let data = metaJson.data(using: .utf8),
                   let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                   let platform = dict["platform"] as? String,
                   !platform.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    pluginName = platform
                    version = dict["version"] as? String
                    author = dict["author"] as? String
                    capabilities = dict["capabilities"] as? [String] ?? []

                    if capabilities.isEmpty {
                        diagnostics.append(
                            PluginValidationDiagnostic(
                                severity: .error,
                                code: "MF_NO_HANDLERS",
                                message: "MusicFree 插件未导出任何支持的方法（至少需要 search / getMediaSource / getLyric 之一）。"
                            )
                        )
                    } else {
                        if !capabilities.contains("search") {
                            diagnostics.append(
                                PluginValidationDiagnostic(
                                    severity: .warning,
                                    code: "MF_MISSING_SEARCH",
                                    message: "未导出 `search(query, page, type)` 方法，将无法在搜歌页检索曲目。"
                                )
                            )
                        }
                        if !capabilities.contains("getMediaSource") {
                            diagnostics.append(
                                PluginValidationDiagnostic(
                                    severity: .warning,
                                    code: "MF_MISSING_MEDIA_SOURCE",
                                    message: "未导出 `getMediaSource(musicItem, quality)` 方法，播放需依赖其他音源解析器。"
                                )
                            )
                        }
                        if !capabilities.contains("getLyric") {
                            diagnostics.append(
                                PluginValidationDiagnostic(
                                    severity: .info,
                                    code: "MF_MISSING_LYRIC",
                                    message: "未导出 `getLyric(musicItem)` 方法，将使用默认歌词聚合源。"
                                )
                            )
                        }
                    }
                } else {
                    let jsErr = ctx.recentLogs().last(where: { $0.level == "error" })?.message
                    let detail = jsErr ?? "缺少必需的 `platform` 字段或未导出任何支持的方法"
                    diagnostics.append(
                        PluginValidationDiagnostic(
                            severity: .error,
                            code: "MF_LOAD_FAILED",
                            message: "MusicFree 插件加载校验失败：\(detail)"
                        )
                    )
                }
            } catch {
                diagnostics.append(
                    PluginValidationDiagnostic(
                        severity: .error,
                        code: "MF_LOAD_FAILED",
                        message: "MusicFree 插件加载校验失败：\(LogRedactor.redact(error.localizedDescription))"
                    )
                )
            }
        } else {
            if !containsRegex(codeWithoutComments, pattern: #"\bplatform\s*:"#) {
                diagnostics.append(
                    PluginValidationDiagnostic(
                        severity: .error,
                        code: "MF_MISSING_PLATFORM",
                        message: "MusicFree 插件缺少必需的 `platform` 字段。"
                    )
                )
            }
        }
    }

    private static func validateLXMusic(
        script: String,
        pluginName: inout String?,
        version: inout String?,
        author: inout String?,
        capabilities: inout [String],
        diagnostics: inout [PluginValidationDiagnostic]
    ) {
        let header = PluginFormatDetector.parseJSDocHeader(code: script)
        pluginName = header["name"]
        version = header["version"]
        author = header["author"]
        capabilities = ["musicUrl"]

        if pluginName == nil {
            diagnostics.append(
                PluginValidationDiagnostic(
                    severity: .warning,
                    code: "LX_MISSING_NAME_HEADER",
                    message: "建议在顶部 JSDoc 注释中声明 `@name` 以便音源列表展示名称。"
                )
            )
        }
        if version == nil {
            diagnostics.append(
                PluginValidationDiagnostic(
                    severity: .warning,
                    code: "LX_MISSING_VERSION_HEADER",
                    message: "建议在顶部 JSDoc 注释中声明 `@version`。"
                )
            )
        }

        let codeWithoutComments = stripJSComments(from: script)
        let hasRequestHandler = containsRegex(codeWithoutComments, pattern: #"(?:EVENT_NAMES\.request|['"]request['"])"#)
            && containsRegex(codeWithoutComments, pattern: #"(?:\bon\s*\(|lx\.on\s*\()"#)
        if !hasRequestHandler {
            diagnostics.append(
                PluginValidationDiagnostic(
                    severity: .error,
                    code: "LX_MISSING_REQUEST_HANDLER",
                    message: "LX 插件缺少 `lx.on(EVENT_NAMES.request, ...)` 请求处理回调。"
                )
            )
        }

        let hasInitedSend = containsRegex(codeWithoutComments, pattern: #"(?:EVENT_NAMES\.inited|['"]inited['"])"#)
            && containsRegex(codeWithoutComments, pattern: #"(?:\bsend\s*\(|lx\.send\s*\()"#)
        if !hasInitedSend {
            diagnostics.append(
                PluginValidationDiagnostic(
                    severity: .error,
                    code: "LX_MISSING_INITED",
                    message: "LX 插件缺少 `lx.send(EVENT_NAMES.inited, { sources })` 初始化声明。"
                )
            )
        }
    }

    private static func validateQTPlugin(
        script: String,
        syntaxValid: Bool,
        pluginName: inout String?,
        version: inout String?,
        capabilities: inout [String],
        diagnostics: inout [PluginValidationDiagnostic]
    ) {
        let codeWithoutComments = stripJSComments(from: script)
        capabilities = ["getMusicUrl"]

        if !containsRegex(codeWithoutComments, pattern: #"\bgetMusicUrl\b"#) {
            diagnostics.append(
                PluginValidationDiagnostic(
                    severity: .error,
                    code: "QT_MISSING_GET_MUSIC_URL",
                    message: "QT 插件缺少 `getMusicUrl(source, songId, quality)` 方法。"
                )
            )
        }

        if syntaxValid {
            do {
                let ctx = try JSPluginContext(
                    label: "validator.qt",
                    httpClient: ValidatorNoopHTTPBridgeClient(),
                    timeoutSeconds: 3
                )
                try ctx.loadBootstrap(named: "bootstrap-qt")
                try ctx.evaluateSync(script, sourceURL: "plugin-studio:///draft-qt.js")
                let infoJson = try ctx.callFunctionSync("__qtGetInfo", arguments: [])
                if let data = infoJson.data(using: .utf8),
                   let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                    pluginName = dict["name"] as? String
                    version = dict["version"] as? String
                    let support = dict["support"] as? [String] ?? []
                    if support.isEmpty {
                        diagnostics.append(
                            PluginValidationDiagnostic(
                                severity: .error,
                                code: "QT_EMPTY_SUPPORT",
                                message: "QT 插件 `MusicPlugin.info.support` 至少需要声明一个支持平台（如 [\"tx\", \"wy\"]）。"
                            )
                        )
                    }
                    let hasFnStr = try? ctx.callFunctionSync(
                        "eval",
                        arguments: ["typeof globalThis.MusicPlugin.getMusicUrl === 'function' ? 'yes' : 'no'"]
                    )
                    if hasFnStr == "no" {
                        diagnostics.append(
                            PluginValidationDiagnostic(
                                severity: .error,
                                code: "QT_INVALID_GET_MUSIC_URL",
                                message: "`globalThis.MusicPlugin.getMusicUrl` 必须是函数。"
                            )
                        )
                    }
                } else {
                    diagnostics.append(
                        PluginValidationDiagnostic(
                            severity: .error,
                            code: "QT_MISSING_INFO",
                            message: "QT 插件缺少有效的 `MusicPlugin.info` 对象。"
                        )
                    )
                }
            } catch {
                diagnostics.append(
                    PluginValidationDiagnostic(
                        severity: .error,
                        code: "QT_LOAD_FAILED",
                        message: "QT 插件加载校验失败：\(LogRedactor.redact(error.localizedDescription))"
                    )
                )
            }
        }
    }

    private static func validateCR3(
        script: String,
        pluginName: inout String?,
        version: inout String?,
        capabilities: inout [String],
        diagnostics: inout [PluginValidationDiagnostic]
    ) {
        let codeWithoutComments = stripJSComments(from: script)
        capabilities = ["cr3"]
        pluginName = firstCapture(in: codeWithoutComments, pattern: #"\bname\s*:\s*['"]([^'"]+)['"]"#)
        version = firstCapture(in: codeWithoutComments, pattern: #"\bversion\s*:\s*['"]([^'"]+)['"]"#)

        if !codeWithoutComments.contains("exports.manifest") && !codeWithoutComments.contains("manifestVersion") {
            diagnostics.append(
                PluginValidationDiagnostic(
                    severity: .error,
                    code: "CR3_MISSING_MANIFEST",
                    message: "CR3 插件缺少 `exports.manifest` 清单声明。"
                )
            )
        }
        if !containsRegex(codeWithoutComments, pattern: #"exports\.activate\b"#) {
            diagnostics.append(
                PluginValidationDiagnostic(
                    severity: .error,
                    code: "CR3_MISSING_ACTIVATE",
                    message: "CR3 插件缺少 `exports.activate(ctx)` 入口函数。"
                )
            )
        }
    }

    // MARK: - Static Security & Portability Checks

    private static func runStaticSecurityAndPortabilityChecks(
        script: String,
        diagnostics: inout [PluginValidationDiagnostic]
    ) {
        let lines = script.components(separatedBy: .newlines)

        let secretPatterns: [(String, String)] = [
            (#"CERU_KEY-[A-Za-z0-9-]+"#, "检测到疑似硬编码的付费密钥 (CERU_KEY)，建议改用 userVariables 让用户自行配置。"),
            (#"(?i)bearer\s+[A-Za-z0-9._\-]{16,}"#, "检测到疑似硬编码的 Bearer Token，请避免明文写入插件源码。"),
            (#"(?i)(?:apiKey|api_key|x-api-key|secretKey|secret_key)\s*[:=]\s*['"][A-Za-z0-9._\-]{12,}['"]"#, "检测到疑似硬编码 API Key，建议通过 `env.getUserVariables()` 读取。")
        ]

        let unsupportedAPIPatterns: [(String, String)] = [
            (#"require\s*\(\s*['"](?:fs|child_process|net|tls|dgram|os|path)['"]\s*\)"#, "沙箱环境不支持 Node 原生系统模块（fs/child_process/net 等），请使用内置 axios / crypto-js / Buffer。"),
            (#"\b(?:XMLHttpRequest|window\.localStorage|document\.cookie)\b"#, "JavaScriptCore 沙箱不包含浏览器 DOM / XMLHttpRequest，请使用内置 `axios`、`lx.request` 或 `customFetch`。")
        ]

        for (index, lineText) in lines.enumerated() {
            let lineNum = index + 1
            let trimmedLine = lineText.trimmingCharacters(in: .whitespaces)
            if trimmedLine.hasPrefix("//") || trimmedLine.hasPrefix("*") { continue }

            for (pattern, msg) in secretPatterns {
                if containsRegex(lineText, pattern: pattern) {
                    diagnostics.append(
                        PluginValidationDiagnostic(
                            severity: .warning,
                            code: "HARDCODED_SECRET",
                            message: msg,
                            line: lineNum
                        )
                    )
                    break
                }
            }

            for (pattern, msg) in unsupportedAPIPatterns {
                if containsRegex(lineText, pattern: pattern) {
                    diagnostics.append(
                        PluginValidationDiagnostic(
                            severity: .warning,
                            code: "UNSUPPORTED_API",
                            message: msg,
                            line: lineNum
                        )
                    )
                    break
                }
            }
        }
    }

    private static func containsRegex(_ text: String, pattern: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return false }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }

    private static func firstCapture(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              match.numberOfRanges >= 2,
              let swiftRange = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[swiftRange])
    }

    private static func firstMatchingLine(in text: String, substring: String) -> Int? {
        let lines = text.components(separatedBy: .newlines)
        for (idx, line) in lines.enumerated() where line.contains(substring) {
            return idx + 1
        }
        return nil
    }

    private static func stripJSComments(from code: String) -> String {
        var result = code
        if let blockRegex = try? NSRegularExpression(pattern: #"/\*[\s\S]*?\*/"#, options: []) {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = blockRegex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: " ")
        }
        // Strip // line comments not preceded by ':' (so https:// URLs stay intact)
        if let lineRegex = try? NSRegularExpression(pattern: #"(?<!:)//[^\r\n]*"#, options: []) {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = lineRegex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "")
        }
        return result
    }
}

private final class ValidatorNoopHTTPBridgeClient: HTTPBridgeClient, Sendable {
    func send(_ request: HTTPBridgeRequest) async throws -> HTTPBridgeResponse {
        throw PluginError.executionFailed("静态校验阶段不发起真实网络请求")
    }
}

// MARK: - Step Runner

public struct PluginStepTestResult<Value: Sendable>: Sendable {
    public let value: Value?
    public let latencyMs: Int
    public let httpTraces: [PluginHTTPTraceEntry]
    public let logs: [PluginLogEntry]
    public let errorMessage: String?
    public let detectedFormat: PluginProtocolKind?

    public var isSuccess: Bool {
        value != nil && errorMessage == nil
    }

    public init(
        value: Value? = nil,
        latencyMs: Int = 0,
        httpTraces: [PluginHTTPTraceEntry] = [],
        logs: [PluginLogEntry] = [],
        errorMessage: String? = nil,
        detectedFormat: PluginProtocolKind? = nil
    ) {
        self.value = value
        self.latencyMs = latencyMs
        self.httpTraces = httpTraces
        self.logs = logs
        self.errorMessage = errorMessage
        self.detectedFormat = detectedFormat
    }
}

public enum PluginStudioRunner {
    public static func testSearch(
        script: String,
        query: String,
        page: Int = 1,
        userVariables: [String: String] = [:],
        httpClient: any HTTPBridgeClient = URLSessionHTTPBridgeClient(),
        timeoutSeconds: TimeInterval = 15
    ) async -> PluginStepTestResult<[Track]> {
        let start = ContinuousClock.now
        let (inspecting, traceOffset) = wrapClient(httpClient)
        var detected: PluginProtocolKind?
        var capturedLogs: [PluginLogEntry] = []

        do {
            let kind = try PluginFormatDetector.detect(code: script)
            detected = kind

            switch kind {
            case .musicFree:
                let adapter = try await MusicFreePluginAdapter(
                    pluginId: "studio.draft",
                    code: script,
                    httpClient: inspecting,
                    userVariablesProvider: { userVariables },
                    timeoutSeconds: timeoutSeconds
                )
                defer { capturedLogs = adapter.recentLogs() }
                let result = try await adapter.search(query: query, page: max(1, page), type: .music)
                return PluginStepTestResult(
                    value: result.tracks,
                    latencyMs: elapsedMs(since: start),
                    httpTraces: inspecting.traces(afterCount: traceOffset),
                    logs: adapter.recentLogs(),
                    errorMessage: nil,
                    detectedFormat: kind
                )

            case .cr3:
                let adapter = try await CR3PluginAdapter(
                    pluginId: "studio.draft",
                    code: script,
                    httpClient: inspecting,
                    userVariablesProvider: { userVariables },
                    timeoutSeconds: timeoutSeconds
                )
                defer { capturedLogs = adapter.recentLogs() }
                guard let provider = adapter.catalogProviders.first(where: { $0.capabilities.contains(.search) }) else {
                    throw PluginError.unsupportedCapability
                }
                let result = try await provider.search(query: query, page: max(1, page), type: .music)
                return PluginStepTestResult(
                    value: result.tracks,
                    latencyMs: elapsedMs(since: start),
                    httpTraces: inspecting.traces(afterCount: traceOffset),
                    logs: adapter.recentLogs(),
                    errorMessage: nil,
                    detectedFormat: kind
                )

            case .lxMusic, .qtPlugin:
                return PluginStepTestResult(
                    value: nil,
                    latencyMs: elapsedMs(since: start),
                    httpTraces: inspecting.traces(afterCount: traceOffset),
                    logs: [],
                    errorMessage: "\(kind.displayBadge) 协议为音频直链解析器，不支持 search 搜歌；请直接在下方使用测试曲目运行 getMediaSource。",
                    detectedFormat: kind
                )
            }
        } catch {
            return PluginStepTestResult(
                value: nil,
                latencyMs: elapsedMs(since: start),
                httpTraces: inspecting.traces(afterCount: traceOffset),
                logs: capturedLogs,
                errorMessage: LogRedactor.redact(error.localizedDescription),
                detectedFormat: detected
            )
        }
    }

    public static func testResolveMedia(
        script: String,
        track: Track,
        quality: AudioQuality = .q320k,
        userVariables: [String: String] = [:],
        httpClient: any HTTPBridgeClient = URLSessionHTTPBridgeClient(),
        timeoutSeconds: TimeInterval = 15
    ) async -> PluginStepTestResult<ResolvedMediaSource> {
        let start = ContinuousClock.now
        let (inspecting, traceOffset) = wrapClient(httpClient)
        var detected: PluginProtocolKind?
        var capturedLogs: [PluginLogEntry] = []

        do {
            let kind = try PluginFormatDetector.detect(code: script)
            detected = kind

            switch kind {
            case .musicFree:
                let adapter = try await MusicFreePluginAdapter(
                    pluginId: "studio.draft",
                    code: script,
                    httpClient: inspecting,
                    userVariablesProvider: { userVariables },
                    timeoutSeconds: timeoutSeconds
                )
                defer { capturedLogs = adapter.recentLogs() }
                let resolved = try await adapter.resolveMedia(track: track, quality: quality)
                return PluginStepTestResult(
                    value: resolved,
                    latencyMs: elapsedMs(since: start),
                    httpTraces: inspecting.traces(afterCount: traceOffset),
                    logs: adapter.recentLogs(),
                    errorMessage: nil,
                    detectedFormat: kind
                )

            case .lxMusic:
                let resolver = try await LXPluginResolver(
                    pluginId: "studio.draft",
                    code: script,
                    httpClient: inspecting,
                    timeoutSeconds: timeoutSeconds
                )
                defer { capturedLogs = resolver.recentLogs() }
                let platform = preferredPlatform(for: track, supported: resolver.supportedQualitiesByPlatform)
                let resolved = try await resolver.resolveURL(platform: platform, track: track, quality: quality)
                return PluginStepTestResult(
                    value: resolved,
                    latencyMs: elapsedMs(since: start),
                    httpTraces: inspecting.traces(afterCount: traceOffset),
                    logs: resolver.recentLogs(),
                    errorMessage: nil,
                    detectedFormat: kind
                )

            case .qtPlugin:
                let resolver = try await QTPluginResolver(
                    pluginId: "studio.draft",
                    code: script,
                    httpClient: inspecting,
                    timeoutSeconds: timeoutSeconds
                )
                defer { capturedLogs = resolver.recentLogs() }
                let platform = preferredPlatform(for: track, supported: resolver.supportedQualitiesByPlatform)
                let resolved = try await resolver.resolveURL(platform: platform, track: track, quality: quality)
                return PluginStepTestResult(
                    value: resolved,
                    latencyMs: elapsedMs(since: start),
                    httpTraces: inspecting.traces(afterCount: traceOffset),
                    logs: resolver.recentLogs(),
                    errorMessage: nil,
                    detectedFormat: kind
                )

            case .cr3:
                let adapter = try await CR3PluginAdapter(
                    pluginId: "studio.draft",
                    code: script,
                    httpClient: inspecting,
                    userVariablesProvider: { userVariables },
                    timeoutSeconds: timeoutSeconds
                )
                defer { capturedLogs = adapter.recentLogs() }
                let platform = preferredPlatform(for: track, supported: adapter.supportedQualitiesByPlatform)
                let resolved = try await adapter.resolveURL(platform: platform, track: track, quality: quality)
                return PluginStepTestResult(
                    value: resolved,
                    latencyMs: elapsedMs(since: start),
                    httpTraces: inspecting.traces(afterCount: traceOffset),
                    logs: adapter.recentLogs(),
                    errorMessage: nil,
                    detectedFormat: kind
                )
            }
        } catch {
            return PluginStepTestResult(
                value: nil,
                latencyMs: elapsedMs(since: start),
                httpTraces: inspecting.traces(afterCount: traceOffset),
                logs: capturedLogs,
                errorMessage: LogRedactor.redact(error.localizedDescription),
                detectedFormat: detected
            )
        }
    }

    public static func testLyric(
        script: String,
        track: Track,
        userVariables: [String: String] = [:],
        httpClient: any HTTPBridgeClient = URLSessionHTTPBridgeClient(),
        timeoutSeconds: TimeInterval = 15
    ) async -> PluginStepTestResult<LyricPayload> {
        let start = ContinuousClock.now
        let (inspecting, traceOffset) = wrapClient(httpClient)
        var detected: PluginProtocolKind?
        var capturedLogs: [PluginLogEntry] = []

        do {
            let kind = try PluginFormatDetector.detect(code: script)
            detected = kind

            switch kind {
            case .musicFree:
                let adapter = try await MusicFreePluginAdapter(
                    pluginId: "studio.draft",
                    code: script,
                    httpClient: inspecting,
                    userVariablesProvider: { userVariables },
                    timeoutSeconds: timeoutSeconds
                )
                defer { capturedLogs = adapter.recentLogs() }
                guard let lyric = try await adapter.fetchLyric(track: track) else {
                    return PluginStepTestResult(
                        value: nil,
                        latencyMs: elapsedMs(since: start),
                        httpTraces: inspecting.traces(afterCount: traceOffset),
                        logs: adapter.recentLogs(),
                        errorMessage: "插件未返回歌词内容（返回为空或未实现 getLyric）。",
                        detectedFormat: kind
                    )
                }
                return PluginStepTestResult(
                    value: lyric,
                    latencyMs: elapsedMs(since: start),
                    httpTraces: inspecting.traces(afterCount: traceOffset),
                    logs: adapter.recentLogs(),
                    errorMessage: nil,
                    detectedFormat: kind
                )

            case .cr3:
                let adapter = try await CR3PluginAdapter(
                    pluginId: "studio.draft",
                    code: script,
                    httpClient: inspecting,
                    userVariablesProvider: { userVariables },
                    timeoutSeconds: timeoutSeconds
                )
                defer { capturedLogs = adapter.recentLogs() }
                let targetProvider = adapter.catalogProviders.first(where: {
                    $0.capabilities.contains(.lyric) && $0.descriptorInfo.platformCode == track.platformCode
                }) ?? adapter.catalogProviders.first(where: { $0.capabilities.contains(.lyric) })
                guard let provider = targetProvider else {
                    throw PluginError.unsupportedCapability
                }
                guard let lyric = try await provider.fetchLyric(track: track) else {
                    return PluginStepTestResult(
                        value: nil,
                        latencyMs: elapsedMs(since: start),
                        httpTraces: inspecting.traces(afterCount: traceOffset),
                        logs: adapter.recentLogs(),
                        errorMessage: "CR3 插件未返回歌词内容。",
                        detectedFormat: kind
                    )
                }
                return PluginStepTestResult(
                    value: lyric,
                    latencyMs: elapsedMs(since: start),
                    httpTraces: inspecting.traces(afterCount: traceOffset),
                    logs: adapter.recentLogs(),
                    errorMessage: nil,
                    detectedFormat: kind
                )

            case .lxMusic, .qtPlugin:
                return PluginStepTestResult(
                    value: nil,
                    latencyMs: elapsedMs(since: start),
                    httpTraces: inspecting.traces(afterCount: traceOffset),
                    logs: [],
                    errorMessage: "\(kind.displayBadge) 协议不支持歌词获取 (getLyric)。",
                    detectedFormat: kind
                )
            }
        } catch {
            return PluginStepTestResult(
                value: nil,
                latencyMs: elapsedMs(since: start),
                httpTraces: inspecting.traces(afterCount: traceOffset),
                logs: capturedLogs,
                errorMessage: LogRedactor.redact(error.localizedDescription),
                detectedFormat: detected
            )
        }
    }

    private static func wrapClient(_ httpClient: any HTTPBridgeClient) -> (InspectingHTTPBridgeClient, Int) {
        if let existing = httpClient as? InspectingHTTPBridgeClient {
            return (existing, existing.snapshotTraces().count)
        }
        return (InspectingHTTPBridgeClient(inner: httpClient), 0)
    }

    private static func preferredPlatform(
        for track: Track,
        supported: [PlatformCode: [AudioQuality]]
    ) -> PlatformCode {
        if let platform = track.platformCode, supported[platform] != nil {
            return platform
        }
        if let firstSupported = supported.keys.first {
            return firstSupported
        }
        return track.platformCode ?? .tx
    }

    private static func elapsedMs(since start: ContinuousClock.Instant) -> Int {
        let duration = start.duration(to: .now)
        let seconds = Double(duration.components.seconds)
        let attoseconds = Double(duration.components.attoseconds) / 1e18
        return max(0, Int(((seconds + attoseconds) * 1000.0).rounded()))
    }
}

// MARK: - Starter Templates

public struct PluginStarterTemplate: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let protocolKind: PluginProtocolKind
    public let code: String

    public init(
        id: String,
        title: String,
        subtitle: String,
        protocolKind: PluginProtocolKind,
        code: String
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.protocolKind = protocolKind
        self.code = code
    }
}

public enum PluginStarterTemplates {
    public static let musicFree = PluginStarterTemplate(
        id: "starter.musicfree",
        title: "MusicFree 搜索 + 播放模板",
        subtitle: "完整实现 search / getMediaSource / getLyric",
        protocolKind: .musicFree,
        code: """
        const axios = require("axios");

        /**
         * MusicFree 协议自定义音源模板
         * 可在 Plugin Studio 中直接校验、单步调试并热安装。
         */
        module.exports = {
          platform: "示例自定义音源",
          version: "1.0.0",
          author: "Plugin Studio",
          description: "支持搜歌、直链解析与歌词获取的 MusicFree 示例模板",
          userVariables: [
            {
              key: "apiBase",
              name: "API 基础地址",
              hint: "例如 https://api.example.com"
            }
          ],

          async search(query, page, type) {
            if (type !== "music") {
              return { isEnd: true, data: [] };
            }
            const vars = (env && env.getUserVariables) ? env.getUserVariables() : {};
            const base = (vars.apiBase || "https://api.example.com").replace(/\\/$/, "");
            const resp = await axios.get(`${base}/search`, {
              params: { q: query, page: page || 1 }
            });
            const list = (resp.data && resp.data.items) || [];
            return {
              isEnd: list.length < 20,
              data: list.map((item) => ({
                id: String(item.id),
                title: item.title || "未知曲目",
                artist: item.artist || "未知歌手",
                album: item.album || "",
                artwork: item.artwork || "",
                duration: Number(item.duration || 0)
              }))
            };
          },

          async getMediaSource(musicItem, quality) {
            const vars = (env && env.getUserVariables) ? env.getUserVariables() : {};
            const base = (vars.apiBase || "https://api.example.com").replace(/\\/$/, "");
            const resp = await axios.get(`${base}/media`, {
              params: { id: musicItem.id, quality: quality || "standard" }
            });
            return {
              url: resp.data.url,
              headers: resp.data.headers || {}
            };
          },

          async getLyric(musicItem) {
            const vars = (env && env.getUserVariables) ? env.getUserVariables() : {};
            const base = (vars.apiBase || "https://api.example.com").replace(/\\/$/, "");
            const resp = await axios.get(`${base}/lyric`, {
              params: { id: musicItem.id }
            });
            return {
              rawLrc: (resp.data && resp.data.lyric) || "",
              translation: (resp.data && resp.data.tlyric) || ""
            };
          }
        };
        """
    )

    public static let lxMusic = PluginStarterTemplate(
        id: "starter.lx",
        title: "LX Music 自定义音源模板",
        subtitle: "基于 globalThis.lx 注册多平台音频解析",
        protocolKind: .lxMusic,
        code: """
        /**
         * @name 示例 LX 自定义音源
         * @description 基于 LX Music 协议的多平台直链解析模板
         * @version 1.0.0
         * @author Plugin Studio
         */
        const { EVENT_NAMES, request, on, send } = globalThis.lx;

        const API_BASE = "https://api.example.com/lx";

        on(EVENT_NAMES.request, ({ source, action, info }) => {
          if (action !== "musicUrl") {
            return Promise.reject(new Error("Unsupported action: " + action));
          }
          const musicInfo = (info && info.musicInfo) || {};
          const songId = musicInfo.songmid || musicInfo.hash || musicInfo.id;
          const quality = (info && info.type) || "320k";

          return new Promise((resolve, reject) => {
            request(
              `${API_BASE}/url?source=${encodeURIComponent(source)}&songId=${encodeURIComponent(songId)}&quality=${encodeURIComponent(quality)}`,
              { method: "GET", headers: { Accept: "application/json" } },
              (err, resp) => {
                if (err) return reject(err);
                const body = typeof resp.body === "string" ? JSON.parse(resp.body) : resp.body;
                if (body && typeof body.url === "string" && body.url.startsWith("http")) {
                  resolve(body.url);
                } else {
                  reject(new Error((body && body.message) || "未解析到有效音频链接"));
                }
              }
            );
          });
        });

        send(EVENT_NAMES.inited, {
          status: true,
          openDevTools: false,
          sources: {
            tx: { name: "QQ音乐", type: "music", actions: ["musicUrl"], qualitys: ["128k", "320k", "flac"] },
            wy: { name: "网易云音乐", type: "music", actions: ["musicUrl"], qualitys: ["128k", "320k", "flac"] }
          }
        });
        """
    )

    public static let qtPlugin = PluginStarterTemplate(
        id: "starter.qt",
        title: "QT 音源解析模板",
        subtitle: "使用 globalThis.MusicPlugin + customFetch",
        protocolKind: .qtPlugin,
        code: """
        /**
         * QT / MusicPlugin 协议自定义音源模板
         */
        globalThis.MusicPlugin = {
          info: {
            name: "示例 QT 音源",
            version: "1.0.0",
            description: "使用 customFetch 解析音频直链的 QT 模板",
            support: ["tx", "wy"]
          },

          async getMusicUrl(source, songId, quality) {
            const url = `https://api.example.com/qt/url?source=${encodeURIComponent(source)}&id=${encodeURIComponent(songId)}&quality=${encodeURIComponent(quality || "320k")}`;
            const raw = await customFetch(url, {
              method: "GET",
              headers: { Accept: "application/json" }
            });
            const data = JSON.parse(raw);
            if (!data || !data.url) {
              throw new Error("未获取到播放直链");
            }
            return data.url;
          }
        };
        """
    )

    public static let all: [PluginStarterTemplate] = [
        musicFree,
        lxMusic,
        qtPlugin
    ]
}
