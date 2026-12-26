import Foundation

/// 解析出来的单条 HTTP 请求（来自 cURL 命令或原始 HTTP 请求文本）
struct CapturedRequest {
    var method: String = "GET"
    var url: String = ""
    var headers: [KeyValue] = []
    var body: String = ""
    var insecure: Bool = false
}

/// 把抓包工具复制的 cURL / 原始 HTTP 请求解析成请求结构
enum CurlParser {
    static func parse(_ text: String) -> CapturedRequest? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("curl ") || lower.hasPrefix("curl.exe ") || lower.hasPrefix("$ curl ") || lower.hasPrefix("$curl ") {
            return parseCurl(stripCurlPrefix(trimmed))
        }
        // 圈X 记录详情复制出来的整段文字（带「请求头 / 请求体 / 响应头」等标签）优先按标签解析
        if hasCaptureLabels(trimmed), let mined = mine(trimmed) {
            return mined
        }
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            let lines = trimmed.components(separatedBy: .newlines)
            let firstLine = (lines.first ?? trimmed).trimmingCharacters(in: .whitespaces)
            if !firstLine.contains(" "), lines.count == 1 {
                return CapturedRequest(method: "GET", url: firstLine, headers: [], body: "", insecure: false)
            }
            // 网址开头的多行文本：可能下面还跟着请求头 / 请求体
            if let mined = mine(trimmed) { return mined }
            if !firstLine.contains(" ") {
                return CapturedRequest(method: "GET", url: firstLine, headers: [], body: "", insecure: false)
            }
            return nil
        }
        if looksLikeRawHTTP(trimmed) {
            return parseRaw(trimmed)
        }
        // 兜底：整段抓包记录 / 任意文本里自动挑出网址、请求头、请求体
        return mine(trimmed)
    }

    private static func hasCaptureLabels(_ text: String) -> Bool {
        let low = text.lowercased()
        let labels = ["请求头", "请求体", "响应头", "响应体", "原始请求地址", "request headers", "request body", "response headers", "response body"]
        return labels.contains { low.contains($0) }
    }

    // MARK: - 预处理

    private static func stripCurlPrefix(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("$") { s = String(s.dropFirst()).trimmingCharacters(in: .whitespaces) }
        // 去掉开头的 curl / curl.exe 命令名
        if let sp = s.firstIndex(where: { $0 == " " || $0 == "\t" || $0 == "\n" }) {
            let cmd = String(s[..<sp]).lowercased()
            if cmd == "curl" || cmd == "curl.exe" {
                s = String(s[sp...])
            }
        }
        return s
    }

    private static func looksLikeRawHTTP(_ text: String) -> Bool {
        let firstLine = text.components(separatedBy: .newlines).first ?? text
        let comps = firstLine.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard comps.count >= 2 else { return false }
        let method = comps[0].uppercased()
        guard ["GET", "POST", "PUT", "DELETE", "PATCH", "HEAD", "OPTIONS"].contains(method) else { return false }
        let target = comps[1]
        return target.hasPrefix("/") || target.lowercased().hasPrefix("http://") || target.lowercased().hasPrefix("https://")
    }

    // MARK: - 原始 HTTP 请求

    private static func parseRaw(_ text: String) -> CapturedRequest? {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let parts = normalized.components(separatedBy: "\n\n")
        let headPart = parts.first ?? normalized
        let body = parts.count > 1 ? parts.dropFirst().joined(separator: "\n\n") : ""
        let lines = headPart.components(separatedBy: "\n")
        guard let first = lines.first else { return nil }
        let comps = first.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard comps.count >= 2 else { return nil }
        let method = comps[0].uppercased()
        let target = comps[1]
        var headers: [KeyValue] = []
        for line in lines.dropFirst() {
            if line.contains("://") { continue }
            if let h = parseHeaderLine(line) { headers.append(h) }
        }
        let host = headers.first(where: { $0.key.lowercased() == "host" })?.value ?? ""
        var url = target
        if !target.lowercased().hasPrefix("http://") && !target.lowercased().hasPrefix("https://") {
            guard !host.isEmpty else { return nil }
            let scheme = host.hasSuffix(":80") ? "http" : "https"
            url = scheme + "://" + host + (target.hasPrefix("/") ? target : "/" + target)
        }
        let cleaned = headers.filter { !isIgnoredHeader($0.key) }
        return CapturedRequest(method: method, url: url, headers: cleaned,
                               body: body.trimmingCharacters(in: .whitespacesAndNewlines), insecure: false)
    }

    // MARK: - cURL

    private static let boolFlags: Set<String> = [
        "-k", "--insecure", "-L", "--location", "-s", "--silent", "-S", "--show-error",
        "-i", "--include", "-v", "--verbose", "--compressed", "--http2", "--http2-prior-knowledge",
        "--http1.1", "--http1.0", "-f", "--fail", "--fail-with-body", "--globoff", "-g",
        "-#", "--progress-bar", "-N", "--no-buffer", "-4", "--ipv4", "-6", "--ipv6",
        "--tlsv1.0", "--tlsv1.1", "--tlsv1.2", "--tlsv1.3", "--ssl", "--ssl-reqd",
        "--location-trusted", "--junk-session-cookies", "-J", "--remote-header-name",
        "-O", "--remote-name", "--no-keepalive", "--raw", "--path-as-is", "--tr-encoding",
        "-I", "--head", "-G", "--get"
    ]

    private static let valueFlags: Set<String> = [
        "-X", "--request", "-H", "--header", "-d", "--data", "--data-raw", "--data-binary",
        "--data-ascii", "--data-urlencode", "--json", "--url", "-b", "--cookie",
        "-A", "--user-agent", "-e", "--referer", "-u", "--user", "--oauth2-bearer",
        "-F", "--form", "--form-string", "-m", "--max-time", "--connect-timeout",
        "-o", "--output", "-x", "--proxy", "--proxy-user", "-U", "--cacert", "--capath",
        "--cert", "--key", "--cert-type", "--key-type", "--pass", "--retry", "--retry-delay",
        "--retry-max-time", "-T", "--upload-file", "--resolve", "--interface",
        "--dns-servers", "--limit-rate", "-w", "--write-out", "-K", "--config",
        "--proto", "--proto-redir", "--ciphers", "-r", "--range", "-C", "--continue-at",
        "-y", "--speed-time", "-Y", "--speed-limit", "--max-redirs", "-z", "--time-cond",
        "--trace", "--trace-ascii", "--stderr", "--output-dir", "--url-query",
        "--unix-socket", "--abstract-unix-socket", "--aws-sigv4", "--variable",
        "--expand-data", "--expand-header", "--expand-url", "--proxy-header", "-E"
    ]

    private static func parseCurl(_ s: String) -> CapturedRequest? {
        let tokens = shellTokens(s)
        guard !tokens.isEmpty else { return nil }
        var method: String? = nil
        var url = ""
        var headers: [KeyValue] = []
        var dataParts: [String] = []
        var insecure = false
        var getMode = false
        var headMode = false
        var i = 0
        while i < tokens.count {
            let t = tokens[i]
            if t.hasPrefix("-") && t.count > 1 {
                var flag = t
                var inlineValue: String? = nil
                if t.hasPrefix("--"), let eq = t.firstIndex(of: "=") {
                    flag = String(t[..<eq])
                    inlineValue = String(t[t.index(after: eq)...])
                } else if !t.hasPrefix("--"), t.count > 2, valueFlags.contains(String(t.prefix(2))) {
                    flag = String(t.prefix(2))
                    inlineValue = String(t.dropFirst(2))
                }
                // 合并的短开关，例如 -sSL
                if inlineValue == nil, !flag.hasPrefix("--"), flag.count > 2 {
                    let chars = Array(flag.dropFirst())
                    if chars.allSatisfy({ boolFlags.contains("-\($0)") }) {
                        if chars.contains("k") { insecure = true }
                        if chars.contains("G") { getMode = true }
                        if chars.contains("I") { headMode = true }
                        i += 1
                        continue
                    }
                }
                func nextValue() -> String? {
                    if let v = inlineValue { return v }
                    if i + 1 < tokens.count {
                        i += 1
                        return tokens[i]
                    }
                    return nil
                }
                switch flag {
                case "-X", "--request":
                    if let v = nextValue() { method = v.uppercased() }
                case "-H", "--header":
                    if let v = nextValue(), let h = parseHeaderLine(v) { headers.append(h) }
                case "-d", "--data", "--data-raw", "--data-binary", "--data-ascii":
                    if let v = nextValue() { dataParts.append(stripAtPrefix(v)) }
                case "--data-urlencode":
                    if let v = nextValue() { dataParts.append(encodeDataURLArg(v)) }
                case "--json":
                    if let v = nextValue() {
                        dataParts.append(v)
                        if !headers.contains(where: { $0.key.lowercased() == "content-type" }) {
                            headers.append(KeyValue(key: "Content-Type", value: "application/json"))
                        }
                    }
                case "--url":
                    if let v = nextValue() { url = v }
                case "-b", "--cookie":
                    if let v = nextValue(), v.contains("=") {
                        if let idx = headers.firstIndex(where: { $0.key.lowercased() == "cookie" }) {
                            headers[idx].value += "; " + v
                        } else {
                            headers.append(KeyValue(key: "Cookie", value: v))
                        }
                    }
                case "-A", "--user-agent":
                    if let v = nextValue() { headers.append(KeyValue(key: "User-Agent", value: v)) }
                case "-e", "--referer":
                    if let v = nextValue() { headers.append(KeyValue(key: "Referer", value: v)) }
                case "-u", "--user":
                    if let v = nextValue() {
                        let b64 = Data(v.utf8).base64EncodedString()
                        headers.append(KeyValue(key: "Authorization", value: "Basic \(b64)"))
                    }
                case "--oauth2-bearer":
                    if let v = nextValue() { headers.append(KeyValue(key: "Authorization", value: "Bearer \(v)")) }
                case "-I", "--head":
                    headMode = true
                case "-G", "--get":
                    getMode = true
                case "-k", "--insecure":
                    insecure = true
                case "-F", "--form", "--form-string":
                    _ = nextValue() // 暂不支持 multipart 文件上传，忽略
                default:
                    if boolFlags.contains(flag) {
                        // 不需要值的开关
                    } else if valueFlags.contains(flag) {
                        _ = nextValue()
                    } else if inlineValue == nil, flag.hasPrefix("--"), i + 1 < tokens.count {
                        let nxt = tokens[i + 1]
                        if !nxt.hasPrefix("-") && !nxt.lowercased().hasPrefix("http") {
                            i += 1
                        }
                    }
                }
                i += 1
                continue
            }
            // 位置参数：URL
            if url.isEmpty {
                let low = t.lowercased()
                if low.hasPrefix("http://") || low.hasPrefix("https://") || t.hasPrefix("/") || t.contains(".") {
                    url = t
                }
            }
            i += 1
        }

        var body = dataParts.joined(separator: "&")
        var finalURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !finalURL.isEmpty else { return nil }
        if getMode && !body.isEmpty {
            finalURL += (finalURL.contains("?") ? "&" : "?") + body
            body = ""
        }
        finalURL = normalizeURL(finalURL, headers: headers)
        guard !finalURL.isEmpty else { return nil }
        var finalMethod = method ?? (getMode ? "GET" : (body.isEmpty ? "GET" : "POST"))
        if headMode && method == nil { finalMethod = "HEAD" }
        let cleaned = headers.filter { !isIgnoredHeader($0.key) }
        return CapturedRequest(method: finalMethod, url: finalURL, headers: cleaned, body: body, insecure: insecure)
    }

    // MARK: - 小工具

    private static func isIgnoredHeader(_ key: String) -> Bool {
        let k = key.lowercased().trimmingCharacters(in: .whitespaces)
        return ["host", "content-length", "accept-encoding", "connection", "keep-alive", "te", "upgrade"].contains(k) || k.hasPrefix(":")
    }

    private static func parseHeaderLine(_ line: String) -> KeyValue? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix(":") else { return nil }
        guard let colon = trimmed.firstIndex(of: ":") else { return nil }
        let key = String(trimmed[..<colon]).trimmingCharacters(in: .whitespaces)
        let value = String(trimmed[trimmed.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return nil }
        return KeyValue(key: key, value: value)
    }

    private static func stripAtPrefix(_ v: String) -> String {
        // -d @file 在手机上读不到文件，原样保留
        return v
    }

    private static func encodeDataURLArg(_ v: String) -> String {
        if let eq = v.firstIndex(of: "=") {
            let name = String(v[..<eq])
            let value = String(v[v.index(after: eq)...])
            if name.isEmpty { return urlEncode(value) }
            return name + "=" + urlEncode(value)
        }
        return urlEncode(v)
    }

    static func urlEncode(_ s: String) -> String {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: set) ?? s
    }

    private static func normalizeURL(_ raw: String, headers: [KeyValue]) -> String {
        var u = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let low = u.lowercased()
        if low.hasPrefix("http://") || low.hasPrefix("https://") { return u }
        if u.hasPrefix("//") { return "https:" + u }
        let host = headers.first(where: { $0.key.lowercased() == "host" })?.value ?? ""
        if u.hasPrefix("/") {
            guard !host.isEmpty else { return "" }
            let scheme = host.hasSuffix(":80") ? "http" : "https"
            return scheme + "://" + host + u
        }
        if u.contains(".") { return "https://" + u }
        return ""
    }

    /// 类 shell 的分词：支持单引号、双引号、$'...' 转义与反斜杠续行
    static func shellTokens(_ s: String) -> [String] {
        var tokens: [String] = []
        var cur = ""
        var hasToken = false
        let chars = Array(s)
        var i = 0
        func flush() {
            if hasToken {
                tokens.append(cur)
                cur = ""
                hasToken = false
            }
        }
        while i < chars.count {
            let c = chars[i]
            if c == " " || c == "\t" || c == "\n" || c == "\r" {
                flush()
                i += 1
                continue
            }
            hasToken = true
            if c == "'" {
                i += 1
                while i < chars.count && chars[i] != "'" {
                    cur.append(chars[i])
                    i += 1
                }
                i += 1
            } else if c == "\"" {
                i += 1
                while i < chars.count && chars[i] != "\"" {
                    if chars[i] == "\\" && i + 1 < chars.count {
                        let n = chars[i + 1]
                        if n == "\n" { i += 2; continue }
                        if n == "\"" || n == "\\" || n == "$" || n == "`" {
                            cur.append(n)
                            i += 2
                            continue
                        }
                        cur.append(chars[i])
                        cur.append(n)
                        i += 2
                        continue
                    }
                    cur.append(chars[i])
                    i += 1
                }
                i += 1
            } else if c == "$" && i + 1 < chars.count && chars[i + 1] == "'" {
                i += 2
                while i < chars.count && chars[i] != "'" {
                    if chars[i] == "\\" && i + 1 < chars.count {
                        let n = chars[i + 1]
                        switch n {
                        case "n": cur.append("\n"); i += 2
                        case "r": cur.append("\r"); i += 2
                        case "t": cur.append("\t"); i += 2
                        case "\\": cur.append("\\"); i += 2
                        case "'": cur.append("'"); i += 2
                        case "\"": cur.append("\""); i += 2
                        case "x":
                            var j = i + 2
                            var hex = ""
                            while j < chars.count && hex.count < 2 && chars[j].isHexDigit {
                                hex.append(chars[j])
                                j += 1
                            }
                            if let v = UInt8(hex, radix: 16) {
                                cur.append(Character(UnicodeScalar(v)))
                            }
                            i = j
                        case "u":
                            var j = i + 2
                            var hex = ""
                            while j < chars.count && hex.count < 4 && chars[j].isHexDigit {
                                hex.append(chars[j])
                                j += 1
                            }
                            if let v = UInt32(hex, radix: 16), let sc = UnicodeScalar(v) {
                                cur.append(Character(sc))
                            }
                            i = j
                        default:
                            cur.append(n)
                            i += 2
                        }
                        continue
                    }
                    cur.append(chars[i])
                    i += 1
                }
                i += 1
            } else if c == "\\" {
                if i + 1 < chars.count {
                    let n = chars[i + 1]
                    if n == "\n" || n == "\r" {
                        i += 2
                        if n == "\r" && i < chars.count && chars[i] == "\n" { i += 1 }
                        continue
                    }
                    cur.append(n)
                    i += 2
                } else {
                    i += 1
                }
            } else {
                cur.append(c)
                i += 1
            }
        }
        flush()
        return tokens
    }

    // MARK: - 通用文本挖掘（整段抓包记录、圈X详情复制的文字等）

    private static let urlPattern = #"https?://[^\s'"<>`\\\)\]\}，,。；;、）】》]+"#

    /// 从任意文本中识别出一条 HTTP 请求：不要求 curl 格式
    static func mine(_ raw: String) -> CapturedRequest? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        text = text.replacingOccurrences(of: "\\/", with: "/")
            .replacingOccurrences(of: "\\u0026", with: "&")
            .replacingOccurrences(of: "\\u003d", with: "=")
            .replacingOccurrences(of: "\\r\\n", with: "\n")
            .replacingOccurrences(of: "\\n", with: "\n")
        text = text.unescapingUnicodeSequences

        let bodySec = labeledSection(text, labels: ["请求体", "request body", "post data", "请求数据", "请求参数"],
                                     stops: ["响应头", "响应体", "response headers", "response body", "返回结果", "响应内容", "返回数据"])
        let headerSec = labeledSection(text, labels: ["请求头", "request headers", "request header"],
                                       stops: ["请求体", "request body", "响应头", "响应体", "response headers", "response body"])
        let urlSec = labeledSection(text, labels: ["原始请求地址", "请求地址", "请求链接", "请求 URL", "请求URL", "request url", "request uri"],
                                    stops: ["请求头", "请求体", "request headers", "request body", "响应头", "响应体", "response headers", "response body", "请求方法", "method"])
        let responseStart = earliestIndex(in: text, of: ["响应头", "响应体", "response headers", "response body", "返回结果", "响应内容", "返回数据"])
        let scope = responseStart.map { String(text[..<$0]) } ?? text

        // 1. URL
        var url: String? = nil
        if let us = urlSec?.content { url = pickURL(in: us) }
        if url == nil { url = pickURL(in: scope) }
        if url == nil { url = pickURL(in: text) }
        guard let finalURL = url, !finalURL.isEmpty else { return nil }

        // 2. 方法
        var method = regexGroup(#"(?im)^\s*(?:method|请求方法|请求方式|方法)\s*[:：]\s*([A-Za-z]+)"#, in: text)?.uppercased()
        if method == nil {
            method = regexGroup(#"\b(GET|POST|PUT|DELETE|PATCH|HEAD|OPTIONS)\b\s+(?:https?://|/)"#, in: scope)?.uppercased()
        }

        // 3. 请求头
        var headers: [KeyValue] = []
        var seen = Set<String>()
        func addHeader(_ h: KeyValue) {
            let key = h.key.trimmingCharacters(in: .whitespaces)
            let low = key.lowercased()
            guard isValidHeaderName(key), !low.isEmpty, !seen.contains(low) else { return }
            seen.insert(low)
            headers.append(KeyValue(key: key, value: h.value))
        }
        if let hs = headerSec?.content {
            for line in hs.components(separatedBy: .newlines) {
                if let h = parseHeaderLine(line), !isIgnoredHeader(h.key) {
                    addHeader(h)
                }
            }
        } else {
            for rawLine in scope.components(separatedBy: .newlines) {
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("{") || line.hasPrefix("[") || line.hasPrefix("<") { break }
                if line.contains("://") { continue }
                if let h = parseHeaderLine(line), !isIgnoredHeader(h.key), !isLikelyResponseHeader(h.key) {
                    addHeader(h)
                }
            }
        }

        // 4. 请求体
        var body = ""
        if let bs = bodySec?.content {
            let t = bs.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty, !["无", "none", "null", "(空)", "（空）", "-", "—"].contains(t.lowercased()) {
                body = t
            }
        } else {
            body = extractBody(from: scope)
        }

        let finalMethod = method ?? (body.isEmpty ? "GET" : "POST")
        let cleaned = headers.filter { !isIgnoredHeader($0.key) }
        return CapturedRequest(method: finalMethod, url: finalURL, headers: cleaned, body: body, insecure: false)
    }

    private static func labeledSection(_ text: String, labels: [String], stops: [String]) -> (range: Range<String.Index>, content: String)? {
        var found: Range<String.Index>? = nil
        var labelLen = 0
        for l in labels {
            if let r = text.range(of: l, options: [.caseInsensitive]) {
                if found == nil || r.lowerBound < found!.lowerBound {
                    found = r
                    labelLen = l.count
                }
            }
        }
        guard let fr = found else { return nil }
        let start = text.index(fr.lowerBound, offsetBy: labelLen)
        var end = text.endIndex
        for s in stops {
            if let sr = text.range(of: s, options: [.caseInsensitive], range: start..<text.endIndex), sr.lowerBound < end {
                end = sr.lowerBound
            }
        }
        let raw = String(text[start..<end])
        let content = raw.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n:："))
        return (start..<end, content)
    }

    private static func earliestIndex(in text: String, of labels: [String]) -> String.Index? {
        var best: String.Index? = nil
        for l in labels {
            if let r = text.range(of: l, options: [.caseInsensitive]) {
                if best == nil || r.lowerBound < best! { best = r.lowerBound }
            }
        }
        return best
    }

    private static func regexGroup(_ pattern: String, in text: String, group: Int = 1) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: []) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)), group < m.numberOfRanges else { return nil }
        let r = m.range(at: group)
        guard r.location != NSNotFound else { return nil }
        return ns.substring(with: r)
    }

    private static func regexGroups(_ pattern: String, in text: String, group: Int = 1) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: []) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            guard group < m.numberOfRanges else { return nil }
            let r = m.range(at: group)
            guard r.location != NSNotFound else { return nil }
            return ns.substring(with: r)
        }
    }

    private static func pickURL(in text: String) -> String? {
        let candidates = regexGroups(urlPattern, in: text).map(cleanURL).filter { !$0.isEmpty }
        guard !candidates.isEmpty else { return nil }
        let lines = text.components(separatedBy: .newlines)
        func isHeaderValue(_ url: String) -> Bool {
            for line in lines where line.contains(url) {
                let low = line.trimmingCharacters(in: .whitespaces).lowercased()
                if low.hasPrefix("referer") || low.hasPrefix("referrer") || low.hasPrefix("origin") || low.hasPrefix("host") || low.hasPrefix("location") {
                    return true
                }
            }
            return false
        }
        let filtered = candidates.filter { !isHeaderValue($0) && !isAssetURL($0) }
        return filtered.first ?? candidates.first
    }

    private static func cleanURL(_ s: String) -> String {
        var u = s
        let trim = CharacterSet(charactersIn: ".,;:!?)]}>'\"`）】》")
        while let last = u.last, String(last).rangeOfCharacter(from: trim) != nil {
            u.removeLast()
        }
        return u
    }

    private static func isAssetURL(_ url: String) -> Bool {
        let low = url.lowercased()
        let path = low.split(separator: "?").first.map(String.init) ?? low
        for ext in [".png", ".jpg", ".jpeg", ".gif", ".webp", ".svg", ".ico", ".css", ".js", ".woff", ".woff2", ".ttf", ".map", ".mp4", ".mp3"] where path.hasSuffix(ext) {
            return true
        }
        return false
    }

    private static func isValidHeaderName(_ s: String) -> Bool {
        guard let first = s.first, first.isASCII, first.isLetter else { return false }
        return s.allSatisfy { c in c.isASCII && (c.isLetter || c.isNumber || c == "-" || c == "_") }
    }

    private static func isLikelyResponseHeader(_ name: String) -> Bool {
        let k = name.lowercased()
        let names: Set<String> = [
            "server", "set-cookie", "vary", "x-request-id", "cf-ray", "via", "age", "expires",
            "etag", "last-modified", "content-encoding", "strict-transport-security", "alt-svc",
            "access-control-allow-origin", "access-control-allow-methods", "access-control-allow-headers",
            "access-control-allow-credentials", "access-control-expose-headers", "x-frame-options",
            "x-content-type-options", "referrer-policy", "x-xss-protection", "nel", "report-to",
            "permissions-policy", "timing-allow-origin", "x-response-time", "date", "status",
            "cache-control", "pragma", "content-disposition", "x-cache", "x-served-by", "x-timer",
            "content-range", "accept-ranges", "x-powered-by", "x-aspnet-version", "x-aspnetmvc-version"
        ]
        return names.contains(k)
    }

    private static func extractBody(from scope: String) -> String {
        let lines = scope.components(separatedBy: .newlines)
        // 1) 空行之后的部分（原始 HTTP 报文风格）
        if let blank = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            let rest = lines[(blank + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !rest.isEmpty, rest.hasPrefix("{") || rest.hasPrefix("[") || rest.contains("=") {
                return rest
            }
        }
        // 2) 文本里的 JSON 对象 / 数组
        if let json = extractJSONObject(from: scope), json.count >= 2 {
            return json
        }
        // 3) 表单
        let form = regexGroup(#"(?m)^[A-Za-z0-9_%.\-\[\]]+=[^\s&]*(?:&[A-Za-z0-9_%.\-\[\]]+=[^\s&]*)+$"#, in: scope)
        return form?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private static func extractJSONObject(from text: String) -> String? {
        let chars = Array(text)
        guard let start = chars.firstIndex(where: { $0 == "{" || $0 == "[" }) else { return nil }
        let open = chars[start]
        let close: Character = open == "{" ? "}" : "]"
        var depth = 0
        var inString = false
        var escape = false
        var end: Int? = nil
        var i = start
        while i < chars.count {
            let c = chars[i]
            if inString {
                if escape { escape = false }
                else if c == "\\" { escape = true }
                else if c == "\"" { inString = false }
            } else if c == "\"" {
                inString = true
            } else if c == open {
                depth += 1
            } else if c == close {
                depth -= 1
                if depth == 0 { end = i; break }
            }
            i += 1
        }
        guard let e = end, e > start else { return nil }
        return String(chars[start...e])
    }
}

/// 导入结果：可直接生成项目或追加为步骤
struct CurlImportResult {
    var project: CheckinProject
    var step: ActionStep
    var variables: [Variable]
    var credentialVariable: String
    var suggestedName: String
    var displayURL: String
}

/// 把解析出的请求变成可运行的签到步骤：自动识别 Cookie / Token 并替换为变量
enum CurlImporter {
    static let expiredPattern = "登录已过期|登录过期|登录失效|请先登录|未登录|重新登录|token\\s*(已)?(失效|过期)|token\\s*expired|invalid\\s*token|session\\s*expired|会话已过期|授权过期|授权已过期|cookie\\s*(已)?(过期|失效)"
    static let alreadyPattern = "已签到|已经签到|今日已签|重复签到|已完成|已经完成|已领取|已经领取|已经签过"
    static let messagePaths = ["msg", "message", "errmsg", "errMsg", "info", "error", "tips", "showMessage", "tip"]

    static func analyze(_ text: String, projectName: String? = nil) -> CurlImportResult? {
        guard let req = CurlParser.parse(text) else { return nil }
        return build(from: req, projectName: projectName)
    }

    static func build(from req: CapturedRequest, projectName: String? = nil) -> CurlImportResult? {
        var variables: [Variable] = []
        let method = req.method.uppercased()

        // 1. 请求头中的 Cookie / Token / 签名
        var headers: [KeyValue] = []
        for h in req.headers {
            let name = h.key.trimmingCharacters(in: .whitespaces)
            var value = h.value.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { continue }
            if isTokenName(name), !value.isEmpty, !value.contains("{{") {
                let vname = uniqueName(base: sanitize(name), existing: variables)
                variables.append(Variable(key: vname, value: value, note: "请求头 \(name)"))
                value = "{{\(vname)}}"
            }
            headers.append(KeyValue(key: name, value: value))
        }

        // 2. 网址参数
        var urlString = req.url
        if let qIdx = urlString.firstIndex(of: "?") {
            let base = String(urlString[..<qIdx])
            var query = String(urlString[urlString.index(after: qIdx)...])
            var fragment = ""
            if let fIdx = query.firstIndex(of: "#") {
                fragment = String(query[fIdx...])
                query = String(query[..<fIdx])
            }
            let rebuilt = query.split(separator: "&", omittingEmptySubsequences: false).map { part -> String in
                let s = String(part)
                guard let eq = s.firstIndex(of: "=") else { return s }
                let k = String(s[..<eq])
                let v = String(s[s.index(after: eq)...])
                let decodedKey = k.removingPercentEncoding ?? k
                guard isTokenName(decodedKey), !v.isEmpty, !v.contains("{{") else { return s }
                let rawValue = v.removingPercentEncoding ?? v
                let vname = uniqueName(base: sanitize(decodedKey), existing: variables)
                variables.append(Variable(key: vname, value: rawValue, note: "网址参数 \(decodedKey)"))
                return "\(k)={{urlencode:\(vname)}}"
            }.joined(separator: "&")
            urlString = base + "?" + rebuilt + fragment
        }

        // 3. 请求体
        var body = req.body
        let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let ct = headers.first(where: { $0.key.lowercased() == "content-type" })?.value.lowercased() ?? ""
        if !trimmedBody.isEmpty {
            if ct.contains("json") || trimmedBody.hasPrefix("{") || trimmedBody.hasPrefix("[") {
                if let data = trimmedBody.data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
                   let rewritten = rewriteJSON(obj, variables: &variables),
                   let out = try? JSONSerialization.data(withJSONObject: rewritten, options: [.withoutEscapingSlashes]),
                   let text = String(data: out, encoding: .utf8) {
                    body = text
                }
            } else if ct.contains("x-www-form-urlencoded") || (trimmedBody.contains("=") && !trimmedBody.hasPrefix("<")) {
                body = rewriteForm(body, variables: &variables)
            }
        }

        // 4. 凭证变量
        let credVar = pickCredential(from: variables)

        // 5. 生成步骤
        var step = ActionStep(kind: .http, name: "每日签到", method: method, url: urlString, headers: headers, body: body)
        var rules = StepRules()
        rules.messagePaths = messagePaths
        rules.expired = [Condition(path: "$raw", op: .regex, value: expiredPattern)]
        rules.alreadyDone = [Condition(path: "$raw", op: .regex, value: alreadyPattern)]
        step.rules = rules

        // 6. 生成项目
        let title = suggestedTitle(for: urlString)
        var project = CheckinProject()
        let trimmedName = projectName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        project.name = trimmedName.isEmpty ? title : trimmedName
        project.emoji = "🎯"
        let display = displayURL(urlString)
        project.notes = "抓包导入：\(method) \(display)"
        project.variables = variables
        project.steps = [step]
        project.allowInsecureTLS = req.insecure
        project.schedule = Schedule(enabled: true, hour: 8, minute: 0)
        project.credential = CredentialState(variableName: credVar.isEmpty ? "cookie" : credVar,
                                             required: !credVar.isEmpty,
                                             capturedAt: credVar.isEmpty ? nil : Date())
        if let v = variables.first(where: { $0.key == credVar }), !v.value.isEmpty {
            project.credential.expiresAt = JWT.expiration(from: v.value)
        }

        return CurlImportResult(project: project, step: step, variables: variables,
                                credentialVariable: credVar, suggestedName: title, displayURL: display)
    }

    // MARK: - 变量识别

    private static let tokenComponents: Set<String> = [
        "token", "tokens", "authorization", "auth", "cookie", "cookies", "session", "sessionid",
        "sid", "jsessionid", "phpsessid", "ticket", "secret", "sign", "signature", "jwt",
        "openid", "unionid", "csrftoken", "xsrf", "apikey", "appkey", "accesstoken", "refreshtoken"
    ]

    static func isTokenName(_ name: String) -> Bool {
        let lower = name.lowercased().trimmingCharacters(in: .whitespaces)
        if lower == "cookie" || lower == "authorization" { return true }
        var comps: [String] = []
        var cur = ""
        for ch in name {
            if ch.isLetter || ch.isNumber {
                if ch.isUppercase && !cur.isEmpty {
                    comps.append(cur.lowercased())
                    cur = ""
                }
                cur.append(ch)
            } else {
                if !cur.isEmpty {
                    comps.append(cur.lowercased())
                    cur = ""
                }
            }
        }
        if !cur.isEmpty { comps.append(cur.lowercased()) }
        for c in comps where tokenComponents.contains(c) { return true }
        if comps.count == 1 {
            let c = comps[0]
            for suf in ["token", "tokens"] where c.hasSuffix(suf) && c.count > suf.count { return true }
            for mid in ["token", "auth", "session"] where c.contains(mid) && c.count > mid.count { return true }
        }
        return false
    }

    static func sanitize(_ name: String) -> String {
        var out = ""
        for ch in name.lowercased() {
            if (ch.isASCII && (ch.isLetter || ch.isNumber)) {
                out.append(ch)
            } else if !out.hasSuffix("_") {
                out.append("_")
            }
        }
        out = out.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        if out.isEmpty { out = "value" }
        if let first = out.first, first.isNumber { out = "v_" + out }
        let reserved: Set<String> = ["date", "datetime", "timestamp", "timestamp_ms", "uuid", "res", "item"]
        if reserved.contains(out) { out = "x_" + out }
        return out
    }

    private static func uniqueName(base: String, existing: [Variable]) -> String {
        var name = base
        var n = 2
        while existing.contains(where: { $0.key == name }) {
            name = "\(base)_\(n)"
            n += 1
        }
        return name
    }

    private static func pickCredential(from variables: [Variable]) -> String {
        let priority = ["cookie", "authorization", "token", "access_token", "accesstoken", "x_token", "ticket", "session", "sessionid", "sid", "sign"]
        for p in priority {
            if variables.contains(where: { $0.key == p }) { return p }
        }
        return variables.first?.key ?? ""
    }

    private static func rewriteJSON(_ obj: Any, variables: inout [Variable]) -> Any? {
        if let dict = obj as? [String: Any] {
            var out = dict
            var changed = false
            for (k, v) in dict {
                if let s = v as? String, !s.isEmpty, !s.contains("{{"), isTokenName(k) {
                    let vname = uniqueName(base: sanitize(k), existing: variables)
                    variables.append(Variable(key: vname, value: s, note: "请求体参数 \(k)"))
                    out[k] = "{{json:\(vname)}}"
                    changed = true
                } else if let nested = rewriteJSON(v, variables: &variables) {
                    out[k] = nested
                    changed = true
                }
            }
            return changed ? out : nil
        }
        if let arr = obj as? [Any] {
            var out: [Any] = []
            var changed = false
            for item in arr {
                if let nested = rewriteJSON(item, variables: &variables) {
                    out.append(nested)
                    changed = true
                } else {
                    out.append(item)
                }
            }
            return changed ? out : nil
        }
        return nil
    }

    private static func rewriteForm(_ body: String, variables: inout [Variable]) -> String {
        body.split(separator: "&", omittingEmptySubsequences: false).map { part -> String in
            let s = String(part)
            guard let eq = s.firstIndex(of: "=") else { return s }
            let k = String(s[..<eq])
            let v = String(s[s.index(after: eq)...])
            let decodedKey = k.removingPercentEncoding ?? k
            guard isTokenName(decodedKey), !v.isEmpty, !v.contains("{{") else { return s }
            let rawValue = v.removingPercentEncoding ?? v
            let vname = uniqueName(base: sanitize(decodedKey), existing: variables)
            variables.append(Variable(key: vname, value: rawValue, note: "请求体参数 \(decodedKey)"))
            return "\(k)={{urlencode:\(vname)}}"
        }.joined(separator: "&")
    }

    // MARK: - 文案

    /// 提取 URL 的主机名（用于匹配已有项目）
    static func host(of urlString: String) -> String {
        let s = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let scheme = s.range(of: "://") else { return "" }
        var rest = String(s[scheme.upperBound...])
        if let cut = rest.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) {
            rest = String(rest[..<cut])
        }
        if let at = rest.lastIndex(of: "@") {
            rest = String(rest[rest.index(after: at)...])
        }
        if let colon = rest.firstIndex(of: ":") {
            rest = String(rest[..<colon])
        }
        return rest.lowercased()
    }

    static func displayURL(_ urlString: String) -> String {
        var s = urlString
        if s.lowercased().hasPrefix("https://") { s = String(s.dropFirst(8)) }
        else if s.lowercased().hasPrefix("http://") { s = String(s.dropFirst(7)) }
        return s
    }

    static func suggestedTitle(for urlString: String) -> String {
        var host = ""
        let stripped = displayURL(urlString)
        if let slash = stripped.firstIndex(of: "/") {
            host = String(stripped[..<slash])
        } else {
            host = stripped
        }
        if let colon = host.firstIndex(of: ":") { host = String(host[..<colon]) }
        if host.isEmpty { return "抓包导入项目" }
        if host.hasPrefix("www.") { host = String(host.dropFirst(4)) }
        let parts = host.split(separator: ".").map(String.init)
        if parts.count >= 2, let last = parts.last, Int(last) == nil {
            return "\(parts[parts.count - 2]).\(last) 签到"
        }
        return "\(host) 签到"
    }
}
