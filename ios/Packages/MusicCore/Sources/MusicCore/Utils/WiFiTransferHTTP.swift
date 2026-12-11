import Foundation

public enum WiFiUploadKind: Equatable, Sendable {
    case audio(extensionName: String)
    case lyric
    case pluginScript

    public var maxAllowedBytes: Int64 {
        switch self {
        case .audio:
            return WiFiTransferPolicy.maxAudioBytes
        case .lyric, .pluginScript:
            return WiFiTransferPolicy.maxTextAssetBytes
        }
    }
}

public enum WiFiTransferPolicy {
    public static let maxHeaderBytes = 16 * 1024
    public static let maxAudioBytes: Int64 = 200 * 1024 * 1024
    public static let maxTextAssetBytes: Int64 = 2 * 1024 * 1024

    public static func sanitizeFileName(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // Take last path component across both POSIX and Windows separators.
        let lastPart = trimmed
            .replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/")
            .last
            .map(String.init) ?? ""
        let cleanedScalars = lastPart.unicodeScalars.filter { scalar in
            !CharacterSet.controlCharacters.contains(scalar) && scalar.value != 0
        }
        let clean = String(String.UnicodeScalarView(cleanedScalars))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty,
              clean.utf8.count <= 255,
              clean != ".",
              clean != "..",
              !clean.hasPrefix(".") else {
            return nil
        }
        return clean
    }

    public static func classifyUpload(fileName: String, allowPluginScripts: Bool) -> WiFiUploadKind? {
        guard let safeName = sanitizeFileName(fileName) else { return nil }
        let ext = (safeName as NSString).pathExtension.lowercased()
        guard !ext.isEmpty else { return nil }
        if LocalLibraryManager.supportedExtensions.contains(ext) {
            return .audio(extensionName: ext)
        }
        if ext == "lrc" {
            return .lyric
        }
        if ext == "js", allowPluginScripts {
            return .pluginScript
        }
        return nil
    }

    public static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for idx in a.indices {
            diff |= a[idx] ^ b[idx]
        }
        return diff == 0
    }

    /// Returns true only for loopback, RFC1918 IPv4, IPv4 link-local, and IPv6 ULA/link-local/loopback hosts.
    public static func isPrivateLANHost(_ rawHost: String) -> Bool {
        var host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let pct = host.firstIndex(of: "%") {
            host = String(host[..<pct])
        }
        if host.hasPrefix("[") && host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        if host.hasPrefix("::ffff:") {
            host = String(host.dropFirst("::ffff:".count))
        }
        if host == "::1" || host == "localhost" {
            return true
        }
        // IPv6 private/link-local: fe80::/10, fc00::/7 (fc.. / fd..)
        if host.contains(":") {
            let firstHex = host.split(separator: ":").first.map(String.init) ?? ""
            if let value = UInt16(firstHex, radix: 16) {
                if (value & 0xFFC0) == 0xFE80 { return true } // fe80::/10
                if (value & 0xFE00) == 0xFC00 { return true } // fc00::/7
            }
            return false
        }
        // IPv4 octets
        let octets = host.split(separator: ".").compactMap { Int($0) }
        guard octets.count == 4, octets.allSatisfy({ (0...255).contains($0) }) else {
            return false
        }
        switch (octets[0], octets[1]) {
        case (127, _):
            return true
        case (10, _):
            return true
        case (172, 16...31):
            return true
        case (192, 168):
            return true
        case (169, 254):
            return true
        default:
            return false
        }
    }

    /// Blocks DNS rebinding by requiring an explicit numeric private-LAN (or localhost) `Host` header.
    public static func isAllowedHostHeader(_ rawHostHeader: String?, expectedPort: UInt16?) -> Bool {
        guard let raw = rawHostHeader?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              !raw.contains("/"),
              !raw.contains("@") else {
            return false
        }

        let hostOnly: String
        let parsedPort: UInt16?
        if raw.hasPrefix("[") {
            guard let closeIdx = raw.firstIndex(of: "]") else { return false }
            hostOnly = String(raw[raw.index(after: raw.startIndex)..<closeIdx])
            let remainder = raw[raw.index(after: closeIdx)...]
            if remainder.isEmpty {
                parsedPort = nil
            } else if remainder.hasPrefix(":"), let port = UInt16(remainder.dropFirst()) {
                parsedPort = port
            } else {
                return false
            }
        } else if let colonIdx = raw.lastIndex(of: ":"), raw.firstIndex(of: ":") == colonIdx {
            hostOnly = String(raw[..<colonIdx])
            guard let port = UInt16(raw[raw.index(after: colonIdx)...]) else { return false }
            parsedPort = port
        } else {
            hostOnly = raw
            parsedPort = nil
        }

        if let expectedPort, let parsedPort, parsedPort != expectedPort {
            return false
        }
        return isPrivateLANHost(hostOnly)
    }

    /// Blocks cross-site browser requests (CSRF / DNS rebinding) via `Origin` and `Sec-Fetch-Site`.
    public static func isAllowedOriginAndFetchSite(origin: String?, secFetchSite: String?) -> Bool {
        if let fetchSite = secFetchSite?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !fetchSite.isEmpty,
           fetchSite != "same-origin" && fetchSite != "none" {
            return false
        }
        if let origin = origin?.trimmingCharacters(in: .whitespacesAndNewlines),
           !origin.isEmpty {
            guard let url = URL(string: origin),
                  let scheme = url.scheme?.lowercased(),
                  (scheme == "http" || scheme == "https"),
                  let host = url.host,
                  isPrivateLANHost(host) else {
                return false
            }
        }
        return true
    }
}

public struct WiFiHTTPRequestHead: Equatable, Sendable {
    public let method: String
    public let path: String
    public let headers: [String: String]
    public let bodyOffset: Int
    public let hasTransferEncoding: Bool
    public let hasDuplicateContentLength: Bool

    public var hasContentLengthHeader: Bool {
        headers["content-length"] != nil
    }

    public var contentLength: Int64? {
        guard let raw = headers["content-length"], let value = Int64(raw), value >= 0 else {
            return nil
        }
        return value
    }

    public var transferPin: String? {
        headers["x-transfer-pin"]?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var decodedFileName: String? {
        guard let raw = headers["x-file-name"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return raw.removingPercentEncoding ?? raw
    }

    public static func parse(from buffer: Data) -> WiFiHTTPRequestHead? {
        let separator = Data("\r\n\r\n".utf8)
        guard let range = buffer.range(of: separator) else {
            return nil
        }
        let headData = buffer.subdata(in: buffer.startIndex..<range.lowerBound)
        guard let headString = String(data: headData, encoding: .utf8) else {
            return nil
        }
        let lines = headString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else { return nil }

        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])
        let path = rawTarget.split(separator: "?", maxSplits: 1).first.map(String.init) ?? "/"

        var headers: [String: String] = [:]
        var hasTransferEncoding = false
        var hasDuplicateContentLength = false
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { continue }
            if key == "transfer-encoding" {
                hasTransferEncoding = true
            }
            if key == "content-length" && headers["content-length"] != nil {
                hasDuplicateContentLength = true
            }
            if headers[key] == nil {
                headers[key] = val
            }
        }
        return WiFiHTTPRequestHead(
            method: method,
            path: path,
            headers: headers,
            bodyOffset: range.upperBound - buffer.startIndex,
            hasTransferEncoding: hasTransferEncoding,
            hasDuplicateContentLength: hasDuplicateContentLength
        )
    }
}

public enum WiFiHTTPResponseBuilder {
    public static func make(
        status: Int,
        reason: String,
        contentType: String,
        body: Data,
        extraHeaders: [(String, String)] = []
    ) -> Data {
        var header = "HTTP/1.1 \(status) \(reason)\r\n"
        header += "Content-Type: \(contentType)\r\n"
        header += "Content-Length: \(body.count)\r\n"
        header += "Cache-Control: no-store\r\n"
        header += "X-Content-Type-Options: nosniff\r\n"
        for (k, v) in extraHeaders {
            header += "\(k): \(v)\r\n"
        }
        header += "Connection: close\r\n\r\n"
        var out = Data(header.utf8)
        out.append(body)
        return out
    }

    public static func json(
        status: Int,
        reason: String,
        ok: Bool,
        message: String,
        extraHeaders: [(String, String)] = []
    ) -> Data {
        let payload: [String: Any] = ["ok": ok, "message": message]
        let body = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{\"ok\":false}".utf8)
        return make(
            status: status,
            reason: reason,
            contentType: "application/json; charset=utf-8",
            body: body,
            extraHeaders: extraHeaders
        )
    }

    public static func uploadPageHTML(allowPluginScripts: Bool) -> Data {
        let acceptList = allowPluginScripts
            ? ".mp3,.m4a,.aac,.flac,.alac,.wav,.aiff,.aif,.lrc,.js"
            : ".mp3,.m4a,.aac,.flac,.alac,.wav,.aiff,.aif,.lrc"
        let pluginHint = allowPluginScripts
            ? "支持音频（FLAC/MP3/M4A/WAV 等）、歌词（.lrc）以及音源插件（.js）"
            : "支持音频（FLAC/MP3/M4A/WAV 等）与歌词（.lrc）"

        let html = """
        <!doctype html>
        <html lang="zh-CN">
        <head>
          <meta charset="utf-8" />
          <meta name="viewport" content="width=device-width,initial-scale=1" />
          <title>Music Wi-Fi 传歌</title>
          <style>
            :root { color-scheme: light dark; }
            body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; margin: 0; padding: 24px 16px; background: #0f1218; color: #f4f6fb; }
            .card { max-width: 560px; margin: 0 auto; background: rgba(255,255,255,0.06); border: 1px solid rgba(255,255,255,0.12); border-radius: 20px; padding: 22px; backdrop-filter: blur(16px); }
            h1 { margin: 0 0 6px; font-size: 22px; }
            p.sub { margin: 0 0 18px; color: #9aa5b8; font-size: 13px; }
            label { display: block; font-size: 13px; color: #c7d0e0; margin-bottom: 6px; }
            input[type="text"] { width: 100%; box-sizing: border-box; padding: 12px 14px; font-size: 18px; letter-spacing: 4px; border-radius: 12px; border: 1px solid rgba(255,255,255,0.18); background: rgba(0,0,0,0.3); color: #fff; margin-bottom: 16px; }
            .drop { border: 2px dashed rgba(90,170,255,0.5); border-radius: 16px; padding: 28px 16px; text-align: center; cursor: pointer; background: rgba(90,170,255,0.08); }
            .drop.drag { background: rgba(90,170,255,0.2); border-color: #6ab7ff; }
            .btn { margin-top: 12px; display: inline-block; padding: 10px 18px; border-radius: 999px; background: #3b82f6; color: #fff; font-weight: 600; border: none; cursor: pointer; }
            .bar { height: 6px; background: rgba(255,255,255,0.12); border-radius: 999px; overflow: hidden; margin-top: 14px; }
            .bar > div { height: 100%; width: 0%; background: #38bdf8; transition: width 0.15s ease; }
            ul { list-style: none; padding: 0; margin: 16px 0 0; font-size: 13px; }
            li { padding: 8px 10px; border-radius: 10px; margin-bottom: 6px; background: rgba(255,255,255,0.05); }
            li.ok { color: #86efac; }
            li.err { color: #fca5a5; }
          </style>
        </head>
        <body>
          <div class="card">
            <h1>Music Wi-Fi 局域网传歌</h1>
            <p class="sub">\(pluginHint)</p>
            <label for="pin">请输入 App 页面显示的 6 位安全 PIN 码</label>
            <input id="pin" type="text" inputmode="numeric" maxlength="6" placeholder="000000" autocomplete="off" />
            <div id="drop" class="drop">
              <div>拖拽文件到此区域，或点击下方选择多个文件</div>
              <input id="picker" type="file" multiple accept="\(acceptList)" style="display:none" />
              <button id="pickBtn" class="btn" type="button">选择文件上传</button>
            </div>
            <div class="bar"><div id="prog"></div></div>
            <ul id="log"></ul>
          </div>
          <script>
            const pinEl = document.getElementById('pin');
            const drop = document.getElementById('drop');
            const picker = document.getElementById('picker');
            const pickBtn = document.getElementById('pickBtn');
            const prog = document.getElementById('prog');
            const log = document.getElementById('log');
            pickBtn.onclick = () => picker.click();
            picker.onchange = () => uploadFiles(Array.from(picker.files || []));
            drop.ondragover = (e) => { e.preventDefault(); drop.classList.add('drag'); };
            drop.ondragleave = () => drop.classList.remove('drag');
            drop.ondrop = (e) => { e.preventDefault(); drop.classList.remove('drag'); uploadFiles(Array.from(e.dataTransfer.files || [])); };
            function appendLog(text, ok) {
              const li = document.createElement('li');
              li.className = ok ? 'ok' : 'err';
              li.textContent = text;
              log.prepend(li);
            }
            async function uploadFiles(files) {
              const pin = pinEl.value.trim();
              if (!pin) { appendLog('请先输入 6 位 PIN 码', false); return; }
              for (const file of files) {
                await new Promise((resolve) => {
                  const xhr = new XMLHttpRequest();
                  xhr.open('POST', '/upload', true);
                  xhr.setRequestHeader('X-Transfer-Pin', pin);
                  xhr.setRequestHeader('X-File-Name', encodeURIComponent(file.name));
                  xhr.upload.onprogress = (e) => {
                    if (e.lengthComputable) prog.style.width = Math.round((e.loaded / e.total) * 100) + '%';
                  };
                  xhr.onload = () => {
                    try {
                      const res = JSON.parse(xhr.responseText);
                      appendLog(file.name + ' — ' + (res.message || xhr.status), !!res.ok);
                    } catch {
                      appendLog(file.name + ' — HTTP ' + xhr.status, xhr.status >= 200 && xhr.status < 300);
                    }
                    resolve();
                  };
                  xhr.onerror = () => { appendLog(file.name + ' — 网络传输中断', false); resolve(); };
                  xhr.send(file);
                });
              }
              prog.style.width = '0%';
              picker.value = '';
            }
          </script>
        </body>
        </html>
        """
        return make(status: 200, reason: "OK", contentType: "text/html; charset=utf-8", body: Data(html.utf8))
    }
}
