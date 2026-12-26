import Foundation
import CoreFoundation

/// 轻量 JSON 路径解析：支持 a.b.c、data.list[0].name、$ / $.data、[0].x
/// 以及模板里常用的类型安全转字符串。
enum JSONPath {
    static func object(from data: Data) -> Any? {
        guard !data.isEmpty else { return nil }
        return try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    static func value(at path: String, in root: Any?) -> Any? {
        guard let root = root else { return nil }
        var p = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if p.isEmpty { return nil }
        if p == "$" { return root }
        if p.hasPrefix("$.") {
            p.removeFirst(2)
        } else if p.hasPrefix("$[") {
            p.removeFirst()
        } else if p.hasPrefix("$") {
            p.removeFirst()
            if p.hasPrefix(".") { p.removeFirst() }
        }
        if p.isEmpty { return root }

        var current: Any? = root
        var idx = p.startIndex
        while idx < p.endIndex {
            let ch = p[idx]
            if ch == "." {
                idx = p.index(after: idx)
                continue
            }
            if ch == "[" {
                guard let close = p[idx...].firstIndex(of: "]") else { return nil }
                let inside = String(p[p.index(after: idx)..<close])
                idx = p.index(after: close)
                if let n = Int(inside) {
                    guard let arr = current as? [Any], n >= 0, n < arr.count else { return nil }
                    current = arr[n]
                } else {
                    let key = inside.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                    guard let dict = current as? [String: Any] else { return nil }
                    current = dict[key]
                }
                continue
            }
            var end = idx
            while end < p.endIndex && p[end] != "." && p[end] != "[" {
                end = p.index(after: end)
            }
            let key = String(p[idx..<end])
            idx = end
            guard let dict = current as? [String: Any] else { return nil }
            current = dict[key]
        }
        return current
    }

    static func stringValue(_ value: Any?) -> String? {
        guard let value = value else { return nil }
        if value is NSNull { return nil }
        if let s = value as? String { return s }
        if let n = value as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() {
                return n.boolValue ? "true" : "false"
            }
            let d = n.doubleValue
            if d == d.rounded() && abs(d) < 9_000_000_000_000_000 {
                return String(Int64(d))
            }
            return String(d)
        }
        if JSONSerialization.isValidJSONObject(value) {
            if let data = try? JSONSerialization.data(withJSONObject: value, options: []),
               let s = String(data: data, encoding: .utf8) {
                return s
            }
        }
        return String(describing: value)
    }

    /// 把 JSON 展开成 "res.data.xxx" 形式的模板变量
    static func flatten(_ value: Any?, prefix: String, into out: inout [String: String], depth: Int = 0) {
        guard depth <= 5, let value = value else { return }
        if let dict = value as? [String: Any] {
            for (k, v) in dict {
                let key = prefix.isEmpty ? k : prefix + "." + k
                if let s = stringValue(v) { out[key] = s }
                if v is [String: Any] || v is [Any] {
                    flatten(v, prefix: key, into: &out, depth: depth + 1)
                }
            }
        } else if let arr = value as? [Any] {
            for (i, v) in arr.enumerated() where i < 30 {
                flatten(v, prefix: "\(prefix)[\(i)]", into: &out, depth: depth + 1)
            }
        }
    }
}

extension String {
    /// 把字面量 "\u4e2d\u6587" 还原成中文（部分接口把中文二次转义了）
    var unescapingUnicodeSequences: String {
        guard contains("\\u") else { return self }
        var result = ""
        var i = startIndex
        while i < endIndex {
            if self[i] == "\\" {
                let n1 = index(after: i)
                if n1 < endIndex, self[n1] == "u" {
                    let n2 = index(after: n1)
                    if distance(from: n2, to: endIndex) >= 4 {
                        let end = index(n2, offsetBy: 4)
                        let hex = String(self[n2..<end])
                        if let code = UInt32(hex, radix: 16), let scalar = UnicodeScalar(code) {
                            result.unicodeScalars.append(scalar)
                            i = end
                            continue
                        }
                    }
                }
            }
            result.append(self[i])
            i = index(after: i)
        }
        return result
    }
}
