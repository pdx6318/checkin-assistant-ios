import Foundation
import CryptoKit

/// 模板渲染：{{变量}}、{{变量|默认值}}、{{urlencode:变量}}、{{json:变量}}、{{base64:变量}}、{{md5:变量}}
/// 内置变量：{{date}} {{datetime}} {{timestamp}} {{timestamp_ms}} {{uuid}}
enum TemplateEngine {
    private static let regex = try? NSRegularExpression(pattern: "\\{\\{\\s*([^{}]+?)\\s*\\}\\}")

    static func render(_ template: String, vars: [String: String], now: Date = Date()) -> String {
        guard template.contains("{{"), let regex = regex else { return template }
        let ns = template as NSString
        let matches = regex.matches(in: template, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return template }
        var output = ""
        var last = 0
        for m in matches {
            if m.range.location > last {
                output += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            }
            let token = ns.substring(with: m.range(at: 1))
            output += resolve(token: token, vars: vars, now: now)
            last = m.range.location + m.range.length
        }
        if last < ns.length {
            output += ns.substring(from: last)
        }
        return output
    }

    static func resolve(token: String, vars: [String: String], now: Date = Date()) -> String {
        var expr = token.trimmingCharacters(in: .whitespacesAndNewlines)
        var defaultValue: String? = nil
        if let bar = expr.firstIndex(of: "|") {
            defaultValue = String(expr[expr.index(after: bar)...])
            expr = String(expr[..<bar]).trimmingCharacters(in: .whitespaces)
        }
        var filter = ""
        if let colon = expr.firstIndex(of: ":") {
            let prefix = String(expr[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            if ["urlencode", "json", "base64", "md5"].contains(prefix) {
                filter = prefix
                expr = String(expr[expr.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            }
        }
        let raw = lookup(expr, vars: vars, now: now) ?? ""
        let value: String
        if let def = defaultValue, raw.isEmpty {
            value = def
        } else {
            value = raw
        }
        switch filter {
        case "urlencode":
            return value.addingPercentEncoding(withAllowedCharacters: urlEncodeAllowed) ?? value
        case "json":
            return jsonEscape(value)
        case "base64":
            return Data(value.utf8).base64EncodedString()
        case "md5":
            let digest = Insecure.MD5.hash(data: Data(value.utf8))
            return digest.map { String(format: "%02x", Int($0)) }.joined()
        default:
            return value
        }
    }

    private static func lookup(_ expr: String, vars: [String: String], now: Date) -> String? {
        if let v = vars[expr] { return v }
        switch expr {
        case "date":
            return DisplayFormat.dayFormatter.string(from: now)
        case "datetime":
            return DisplayFormat.dateTimeFormatter.string(from: now)
        case "timestamp":
            return String(Int(now.timeIntervalSince1970))
        case "timestamp_ms":
            return String(Int(now.timeIntervalSince1970 * 1000))
        case "uuid":
            return UUID().uuidString
        default:
            return nil
        }
    }

    /// RFC 3986 非保留字符：字母、数字与 -._~（点号不编码）
    private static let urlEncodeAllowed: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-._~")
        return set
    }()

    static func jsonEscape(_ s: String) -> String {
        var out = ""
        for ch in s.unicodeScalars {
            switch ch.value {
            case 34: out += "\\\""
            case 92: out += "\\\\"
            case 10: out += "\\n"
            case 13: out += "\\r"
            case 9: out += "\\t"
            case 0..<32:
                out += String(format: "\\u%04x", ch.value)
            default:
                out.unicodeScalars.append(ch)
            }
        }
        return out
    }
}
