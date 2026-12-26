import Foundation

/// 从剪贴板自动识别出的抓包请求，用于首页提示条
struct ClipboardCandidate: Identifiable {
    let id = UUID()
    let text: String
    let method: String
    let displayURL: String
    let projectName: String
    let variables: [Variable]
    let credentialVariable: String
    let matchedProjectID: UUID?
    let matchedProjectName: String?
    let result: CurlImportResult
}

extension CheckinProject {
    /// 用新抓包识别出的变量覆盖已有项目：同名变量更新值，新变量追加；并刷新凭证时间
    mutating func mergeCaptured(_ vars: [Variable], credentialKey: String, now: Date = Date()) {
        for v in vars where !v.key.isEmpty {
            if let idx = variables.firstIndex(where: { $0.key == v.key }) {
                variables[idx].value = v.value
                if variables[idx].note.isEmpty { variables[idx].note = v.note }
            } else {
                variables.append(v)
            }
        }
        let key = credentialKey.isEmpty ? (vars.first?.key ?? credential.variableName) : credentialKey
        if let cred = vars.first(where: { $0.key == key }) ?? vars.first, !cred.value.isEmpty {
            credential.variableName = cred.key
            credential.required = true
            credential.capturedAt = now
            credential.expiredFlag = false
            credential.lastReason = ""
            credential.expiresAt = JWT.expiration(from: cred.value)
        }
    }
}
