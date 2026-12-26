import Foundation

enum CookieUtil {
    /// 从响应头解析 Set-Cookie。兼容多条 Set-Cookie 被合并成一个字符串的情况（如 "a=1; Path=/, b=2; Path=/"）。
    static func setCookies(from headers: [String: String]) -> [(name: String, value: String)] {
        var parts: [String] = []
        for (k, v) in headers where k.lowercased() == "set-cookie" {
            parts.append(contentsOf: splitCombined(v))
        }
        var result: [(String, String)] = []
        for part in parts {
            let first = part.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: true).first.map(String.init) ?? ""
            guard let eq = first.firstIndex(of: "=") else { continue }
            let name = first[..<eq].trimmingCharacters(in: .whitespaces)
            let value = first[first.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if !name.isEmpty {
                result.append((name, value))
            }
        }
        return result
    }

    /// 按 ", name=" 边界拆分（不会拆开 Expires=Wed, 21 Oct ... 里的逗号）
    static func splitCombined(_ header: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: ",\\s*(?=[A-Za-z0-9_\\-\\.]+=)") else { return [header] }
        let ns = header as NSString
        let matches = regex.matches(in: header, range: NSRange(location: 0, length: ns.length))
        var parts: [String] = []
        var last = 0
        for m in matches {
            if m.range.location >= last {
                parts.append(ns.substring(with: NSRange(location: last, length: m.range.location - last)))
            }
            last = m.range.location + m.range.length
        }
        parts.append(ns.substring(from: last))
        return parts
    }

    static func header(from cookies: [(name: String, value: String)]) -> String {
        cookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    /// 把多组 Cookie 合并（后来的同名覆盖先前的，保留首次出现的顺序）
    static func merge(_ existing: [(name: String, value: String)], with new: [(name: String, value: String)]) -> [(name: String, value: String)] {
        var result = existing
        for item in new {
            if let idx = result.firstIndex(where: { $0.name == item.name }) {
                result[idx] = item
            } else {
                result.append(item)
            }
        }
        return result
    }
}
