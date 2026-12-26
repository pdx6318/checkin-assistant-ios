import Foundation

/// JWT 过期时间识别：变量值只要是 JWT（可带 Bearer / BEARER 前缀）就能解析出 exp
enum JWT {
    static func token(from value: String) -> String? {
        var s = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.count > 7, s.prefix(7).lowercased() == "bearer " {
            s = String(s.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if s.hasPrefix("\""), s.hasSuffix("\""), s.count >= 2 {
            s = String(s.dropFirst().dropLast())
        }
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count >= 8, parts[1].count >= 8 else { return nil }
        guard let headerData = base64URLDecode(String(parts[0])),
              let headerAny = try? JSONSerialization.jsonObject(with: headerData),
              let header = headerAny as? [String: Any] else { return nil }
        guard header["alg"] != nil || header["typ"] != nil else { return nil }
        return s
    }

    static func expiration(from value: String) -> Date? {
        guard let token = token(from: value) else { return nil }
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, let data = base64URLDecode(String(parts[1])),
              let objAny = try? JSONSerialization.jsonObject(with: data),
              let obj = objAny as? [String: Any] else { return nil }
        if let exp = obj["exp"] as? Double { return Date(timeIntervalSince1970: exp) }
        if let exp = obj["exp"] as? Int { return Date(timeIntervalSince1970: Double(exp)) }
        if let exp = obj["exp"] as? NSNumber { return Date(timeIntervalSince1970: exp.doubleValue) }
        return nil
    }

    static func base64URLDecode(_ s: String) -> Data? {
        var str = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while str.count % 4 != 0 { str += "=" }
        return Data(base64Encoded: str, options: [.ignoreUnknownCharacters])
    }
}

/// 根据变量里的 JWT 自动更新过期时间
func updateCredentialExpiry(_ credential: inout CredentialState, vars: [String: String], now: Date = Date()) {
    guard let value = vars[credential.variableName], !value.isEmpty else { return }
    guard let exp = JWT.expiration(from: value) else { return }
    credential.expiresAt = exp
    if exp <= now {
        credential.expiredFlag = true
        if credential.lastReason.isEmpty { credential.lastReason = "JWT 已过期" }
    }
}
