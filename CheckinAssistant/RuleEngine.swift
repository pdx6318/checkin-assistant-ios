import Foundation

/// 一次请求/响应的判定上下文
struct RuleContext {
    var json: Any?
    var rawBody: String
    var headers: [String: String]
    var statusCode: Int
}

enum RuleEngine {
    static func fieldValue(path: String, in ctx: RuleContext) -> Any? {
        let p = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if p.isEmpty { return nil }
        let lower = p.lowercased()
        if lower == "$raw" || lower == "$body" { return ctx.rawBody }
        if lower == "$status" || lower == "$statuscode" { return ctx.statusCode }
        if lower.hasPrefix("header.") {
            let name = String(p.dropFirst("header.".count)).lowercased()
            return ctx.headers[name]
        }
        return JSONPath.value(at: p, in: ctx.json)
    }

    static func fieldString(path: String, in ctx: RuleContext) -> String? {
        let v = fieldValue(path: path, in: ctx)
        return JSONPath.stringValue(v)?.unescapingUnicodeSequences
    }

    static func evaluate(_ cond: Condition, in ctx: RuleContext) -> Bool {
        let raw = fieldValue(path: cond.path, in: ctx)
        let exists = raw != nil && !(raw is NSNull)
        let actual = fieldString(path: cond.path, in: ctx) ?? ""
        let expected = cond.value.unescapingUnicodeSequences
        switch cond.op {
        case .exists:
            return exists
        case .notExists:
            return !exists
        case .truthy:
            if !exists { return false }
            let t = actual.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return !(t.isEmpty || t == "0" || t == "false" || t == "null" || t == "[]" || t == "{}")
        case .equals:
            return actual == expected
        case .notEquals:
            return actual != expected
        case .contains:
            return actual.contains(expected)
        case .notContains:
            return !actual.contains(expected)
        case .regex:
            return actual.range(of: expected, options: [.regularExpression]) != nil
        case .gt:
            if let a = Double(actual), let b = Double(expected) { return a > b }
            return actual > expected
        case .lt:
            if let a = Double(actual), let b = Double(expected) { return a < b }
            return actual < expected
        }
    }

    static func all(_ conds: [Condition], in ctx: RuleContext) -> Bool {
        guard !conds.isEmpty else { return false }
        return conds.allSatisfy { evaluate($0, in: ctx) }
    }

    /// 判定顺序：网络错误 → 凭证过期（规则 + HTTP 401）→ 成功 → 已完成 → 默认（2xx 成功）
    static func classify(rules: StepRules, in ctx: RuleContext, networkError: String?) -> StepOutcome {
        if networkError != nil { return .failed }
        if !rules.expired.isEmpty && all(rules.expired, in: ctx) { return .expired }
        if ctx.statusCode == 401 { return .expired }
        if !rules.success.isEmpty {
            if all(rules.success, in: ctx) { return .success }
            if !rules.alreadyDone.isEmpty && all(rules.alreadyDone, in: ctx) { return .alreadyDone }
            return .failed
        }
        if !rules.alreadyDone.isEmpty && all(rules.alreadyDone, in: ctx) { return .alreadyDone }
        return (200...299).contains(ctx.statusCode) ? .success : .failed
    }

    static func message(rules: StepRules, outcome: StepOutcome, in ctx: RuleContext, mergedVars: [String: String]) -> String {
        var template = ""
        switch outcome {
        case .success: template = rules.successTemplate
        case .alreadyDone: template = rules.alreadyTemplate
        case .failed: template = rules.failureTemplate
        case .expired: template = ""
        }
        if !template.isEmpty {
            let rendered = TemplateEngine.render(template, vars: mergedVars).trimmingCharacters(in: .whitespacesAndNewlines)
            if !rendered.isEmpty { return rendered }
        }
        for p in rules.messagePaths where !p.trimmingCharacters(in: .whitespaces).isEmpty {
            if let s = fieldString(path: p, in: ctx) {
                let oneLine = s.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                if !oneLine.isEmpty { return String(oneLine.prefix(200)) }
            }
        }
        let snippet = ctx.rawBody.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if !snippet.isEmpty { return String(snippet.prefix(160)) }
        return outcome.title
    }
}
