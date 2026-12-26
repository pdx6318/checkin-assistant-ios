import Foundation

struct RunResult {
    var summary: RunSummary
    var variables: [String: String]
    var credential: CredentialState?
}

/// 一次运行期间的流水线状态
@MainActor
private final class PipelineState {
    var vars: [String: String]
    var scope: [String: String] = [:]
    var credential: CredentialState
    var logs: [StepLog] = []
    var hadExpired = false
    var hadFailed = false
    var hadSuccess = false
    var hadAlready = false
    var stop = false
    var expiryReason = ""
    var lastJSON: Any? = nil
    var lastRaw: String = ""

    init(vars: [String: String], credential: CredentialState) {
        self.vars = vars
        self.credential = credential
    }

    var allVars: [String: String] {
        if scope.isEmpty { return vars }
        var merged = vars
        for (k, v) in scope { merged[k] = v }
        return merged
    }
}

@MainActor
final class CheckinEngine {
    private let protocolClasses: [AnyClass]?
    private let runner: ScriptRunner

    init(protocolClasses: [AnyClass]? = nil) {
        self.protocolClasses = protocolClasses
        self.runner = ScriptRunner(protocolClasses: protocolClasses)
    }

    static func variableDict(_ list: [Variable]) -> [String: String] {
        var dict: [String: String] = [:]
        for v in list {
            let key = v.key.trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty { dict[key] = v.value }
        }
        return dict
    }

    func run(project: CheckinProject, trigger: String = "manual") async -> RunResult {
        if project.engine == .script {
            return await runScript(project: project, trigger: trigger)
        }
        return await runPipeline(project: project, trigger: trigger)
    }

    // MARK: - JS 脚本模式

    private func runScript(project: CheckinProject, trigger: String) async -> RunResult {
        let started = Date()
        let vars = Self.variableDict(project.variables)
        var credential = project.credential

        if credential.required {
            let value = (vars[credential.variableName] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty {
                return blockedResult(project: project, vars: vars, credential: credential, started: started, trigger: trigger, reason: "尚未配置「\(credential.variableName)」，请先填写或在网页中获取", isExpired: false)
            }
            if credential.expiredFlag || (credential.expiresAt.map { $0 <= started } ?? false) {
                return blockedResult(project: project, vars: vars, credential: credential, started: started, trigger: trigger, reason: "凭证已过期，请重新获取「\(credential.variableName)」", isExpired: true)
            }
        }

        let out = await runner.run(script: project.script, variables: vars, allowInsecure: project.allowInsecureTLS)
        let updatedVars = out.variables

        let notifText = out.notifications.map { "\($0.title)\n\($0.subtitle)\n\($0.body)" }.joined(separator: "\n")
        let allText = notifText + "\n" + out.logs.joined(separator: "\n") + "\n" + out.finishValue

        var status: RunStatus = .success
        var statusReason = ""
        if let err = out.error {
            status = .failed
            statusReason = err
        } else if Self.matchesAny(text: allText, keywords: CredentialHeuristics.expiredKeywords) {
            status = .expired
            credential.expiredFlag = true
            credential.lastReason = "脚本提示凭证失效"
            statusReason = "脚本提示凭证失效"
        } else if Self.matchesAny(text: notifText, keywords: CredentialHeuristics.failureKeywords) || out.logs.contains(where: { $0.contains("❌") }) {
            status = .failed
            statusReason = "脚本执行过程中有失败项"
        } else if Self.matchesAny(text: allText, keywords: CredentialHeuristics.alreadyKeywords) {
            status = .alreadyDone
        }

        updateCredentialExpiry(&credential, vars: updatedVars, now: Date())

        let headline: String
        if let first = out.notifications.first, !first.subtitle.isEmpty {
            headline = first.subtitle
        } else if let first = out.notifications.first, !first.title.isEmpty {
            headline = first.title
        } else if status == .failed {
            headline = statusReason.isEmpty ? "脚本执行失败" : statusReason
        } else if status == .expired {
            headline = "凭证已过期，请重新获取"
        } else {
            headline = out.error == nil ? "脚本执行完成（\(status.title)）" : status.title
        }

        let detail: String
        if !out.notifications.isEmpty {
            detail = out.notifications.map { n in
                var lines: [String] = []
                if !n.title.isEmpty { lines.append("【\(n.title)】") }
                if !n.subtitle.isEmpty { lines.append(n.subtitle) }
                if !n.body.isEmpty { lines.append(n.body) }
                return lines.joined(separator: "\n")
            }.joined(separator: "\n\n")
        } else {
            detail = out.logs.joined(separator: "\n")
        }

        var logLines = out.logs
        if !out.notifications.isEmpty {
            logLines.append("—— $notify 通知 ——")
            for n in out.notifications {
                logLines.append("[\(n.title)] \(n.subtitle)")
                if !n.body.isEmpty { logLines.append(n.body) }
            }
        }
        let logDetail = String(logLines.joined(separator: "\n").prefix(8000))
        let outcome: StepOutcome
        switch status {
        case .success: outcome = .success
        case .alreadyDone: outcome = .alreadyDone
        case .expired: outcome = .expired
        default: outcome = .failed
        }
        let log = StepLog(name: "脚本运行日志", outcome: outcome, message: headline, httpStatus: nil, durationMs: out.durationMs, detail: logDetail, depth: 0)
        let fallbackDetail = detail.isEmpty ? String(logLines.joined(separator: "\n").prefix(8000)) : detail
        let summary = RunSummary(
            date: Date(),
            status: status,
            headline: String(headline.prefix(120)),
            detail: String(fallbackDetail.prefix(8000)),
            durationMs: Int(Date().timeIntervalSince(started) * 1000),
            trigger: trigger,
            stepLogs: [log]
        )
        return RunResult(summary: summary, variables: updatedVars, credential: credential)
    }

    // MARK: - 可视化步骤模式

    private func runPipeline(project: CheckinProject, trigger: String) async -> RunResult {
        let started = Date()
        let vars = Self.variableDict(project.variables)
        var credential = project.credential

        if credential.required {
            let value = (vars[credential.variableName] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty {
                return blockedResult(project: project, vars: vars, credential: credential, started: started, trigger: trigger, reason: "尚未配置「\(credential.variableName)」，请先填写或在网页中获取", isExpired: false)
            }
            if credential.expiredFlag || (credential.expiresAt.map { $0 <= started } ?? false) {
                return blockedResult(project: project, vars: vars, credential: credential, started: started, trigger: trigger, reason: "凭证已过期，请重新获取「\(credential.variableName)」", isExpired: true)
            }
        }
        if project.steps.isEmpty {
            let summary = RunSummary(date: Date(), status: .failed, headline: "还没有配置执行步骤", detail: "请先在项目中添加至少一个 HTTP 请求步骤。", durationMs: Int(Date().timeIntervalSince(started) * 1000), trigger: trigger, stepLogs: [])
            return RunResult(summary: summary, variables: vars, credential: credential)
        }

        let client = HTTPClient(allowInsecure: project.allowInsecureTLS, protocolClasses: protocolClasses)
        let state = PipelineState(vars: vars, credential: credential)
        await executeSteps(project.steps, client: client, state: state, depth: 0)
        client.finish()

        updateCredentialExpiry(&state.credential, vars: state.vars, now: Date())

        let status: RunStatus
        if state.hadExpired {
            status = .expired
        } else if state.hadFailed {
            status = (state.hadSuccess || state.hadAlready) ? .partial : .failed
        } else if state.hadSuccess {
            status = .success
        } else if state.hadAlready {
            status = .alreadyDone
        } else {
            status = .failed
        }

        let headline: String
        switch status {
        case .expired:
            headline = state.expiryReason.isEmpty ? "凭证已过期，请重新获取" : "凭证已过期：\(state.expiryReason)"
        case .partial:
            headline = "部分步骤失败，请查看明细"
        case .failed:
            if let firstFail = state.logs.first(where: { $0.outcome == .failed }) {
                headline = firstFail.message.isEmpty ? "执行失败" : "执行失败：\(firstFail.message)"
            } else {
                headline = "执行失败"
            }
        case .success:
            if let first = state.logs.first(where: { $0.outcome == .success && $0.highlight && !$0.message.isEmpty }) {
                headline = first.message
            } else if let any = state.logs.first(where: { $0.outcome == .success && !$0.message.isEmpty }) {
                headline = any.message
            } else {
                headline = "执行成功"
            }
        case .alreadyDone:
            if let first = state.logs.first(where: { $0.outcome == .alreadyDone && $0.highlight && !$0.message.isEmpty }) {
                headline = first.message
            } else if let any = state.logs.first(where: { $0.outcome == .alreadyDone && !$0.message.isEmpty }) {
                headline = any.message
            } else {
                headline = "今日已完成"
            }
        case .missingCredential:
            headline = "尚未配置凭证"
        }

        let detail = state.logs.map { "\($0.outcome.mark) \($0.name.isEmpty ? "步骤" : $0.name)：\($0.message)" }.joined(separator: "\n")
        let summary = RunSummary(
            date: Date(),
            status: status,
            headline: String(headline.prefix(160)),
            detail: String(detail.prefix(8000)),
            durationMs: Int(Date().timeIntervalSince(started) * 1000),
            trigger: trigger,
            stepLogs: state.logs
        )
        return RunResult(summary: summary, variables: state.vars, credential: state.credential)
    }

    private func blockedResult(project: CheckinProject, vars: [String: String], credential: CredentialState, started: Date, trigger: String, reason: String, isExpired: Bool) -> RunResult {
        let status: RunStatus = isExpired ? .expired : .missingCredential
        let detail: String
        if project.webCapture.enabled {
            detail = "打开项目 → 点击「打开网页获取 \(project.webCapture.variableName)」，登录后会自动保存。"
        } else {
            detail = "打开项目 → 在「变量」里填写「\(credential.variableName)」后重试。"
        }
        let log = StepLog(name: "凭证检查", outcome: isExpired ? .expired : .failed, message: reason, httpStatus: nil, durationMs: 0, detail: detail, depth: 0)
        let summary = RunSummary(date: Date(), status: status, headline: reason, detail: detail, durationMs: Int(Date().timeIntervalSince(started) * 1000), trigger: trigger, stepLogs: [log])
        return RunResult(summary: summary, variables: vars, credential: credential)
    }

    private func executeSteps(_ steps: [ActionStep], client: HTTPClient, state: PipelineState, depth: Int) async {
        for step in steps {
            if state.stop { break }
            switch step.kind {
            case .http:
                await executeHTTP(step, client: client, state: state, depth: depth)
            case .forEach:
                await executeForEach(step, client: client, state: state, depth: depth)
            }
        }
    }

    private func executeHTTP(_ step: ActionStep, client: HTTPClient, state: PipelineState, depth: Int) async {
        let stepStart = Date()
        let stepName = step.name.isEmpty ? "HTTP 请求" : step.name
        let env = state.allVars

        let urlString = TemplateEngine.render(step.url, vars: env).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: urlString), let scheme = url.scheme, !scheme.isEmpty, url.host != nil else {
            let log = StepLog(name: stepName, outcome: .failed, message: "URL 无效：\(urlString.isEmpty ? "(空)" : urlString)", httpStatus: nil, durationMs: 0, detail: "请检查步骤的 URL 以及引用的变量是否已填写。", depth: depth)
            state.logs.append(log)
            state.hadFailed = true
            if !step.continueOnFailure && depth == 0 { state.stop = true }
            return
        }

        var headers: [String: String] = [:]
        for kv in step.headers {
            let key = TemplateEngine.render(kv.key, vars: env).trimmingCharacters(in: .whitespacesAndNewlines)
            if key.isEmpty { continue }
            headers[key] = TemplateEngine.render(kv.value, vars: env)
        }
        let method = step.method.uppercased().isEmpty ? "GET" : step.method.uppercased()
        let bodyText = TemplateEngine.render(step.body, vars: env)
        let bodyData: Data? = bodyText.isEmpty ? nil : bodyText.data(using: .utf8)

        let res = await client.send(url: url, method: method, headers: headers, body: bodyData)

        // 捕获 Set-Cookie
        if step.captureCookies && !res.setCookies.isEmpty {
            let cookieVar = step.cookieVariable.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "cookie" : step.cookieVariable.trimmingCharacters(in: .whitespacesAndNewlines)
            state.vars[cookieVar] = CookieUtil.header(from: res.setCookies)
            if state.credential.variableName == cookieVar {
                state.credential.capturedAt = Date()
                state.credential.expiredFlag = false
                state.credential.lastReason = ""
            }
        }

        let json: Any? = res.error == nil ? JSONPath.object(from: res.body) : nil
        state.lastJSON = json
        state.lastRaw = res.bodyText

        let ctx = RuleContext(json: json, rawBody: res.bodyText, headers: res.headers, statusCode: res.statusCode)
        let outcome = RuleEngine.classify(rules: step.rules, in: ctx, networkError: res.error)

        var merged = state.allVars
        if json != nil {
            JSONPath.flatten(json, prefix: "res", into: &merged)
        }
        merged["res.status"] = String(res.statusCode)
        let message = res.error ?? RuleEngine.message(rules: step.rules, outcome: outcome, in: ctx, mergedVars: merged)

        // 变量提取
        var extracted: [String] = []
        for ex in step.extractors {
            let key = ex.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if key.isEmpty { continue }
            if let value = Self.extractValue(ex, ctx: ctx) {
                state.vars[key] = value
                extracted.append("\(key) = \(value)")
            }
        }

        let log = StepLog(
            name: stepName,
            outcome: outcome,
            message: String(message.prefix(300)),
            httpStatus: res.error == nil ? res.statusCode : nil,
            durationMs: Int(Date().timeIntervalSince(stepStart) * 1000),
            detail: Self.logDetail(res: res, extracted: extracted),
            depth: depth,
            highlight: step.rules.headline
        )
        state.logs.append(log)

        switch outcome {
        case .success:
            state.hadSuccess = true
        case .alreadyDone:
            state.hadAlready = true
        case .expired:
            state.hadExpired = true
            state.stop = true
            state.credential.expiredFlag = true
            state.credential.lastReason = message
            state.expiryReason = message
        case .failed:
            state.hadFailed = true
            if !step.continueOnFailure && depth == 0 {
                state.stop = true
            }
        }

        if step.delayAfterMs > 0 && !state.stop {
            try? await Task.sleep(nanoseconds: UInt64(max(0, step.delayAfterMs)) * 1_000_000)
        }
    }

    private func executeForEach(_ step: ActionStep, client: HTTPClient, state: PipelineState, depth: Int) async {
        let loopStart = Date()
        let stepName = step.name.isEmpty ? "循环任务" : step.name
        let env = state.allVars
        let path = TemplateEngine.render(step.arrayPath, vars: env).trimmingCharacters(in: .whitespacesAndNewlines)
        let root = state.lastJSON

        var items: [Any] = []
        if let arr = JSONPath.value(at: path, in: root) as? [Any] {
            items = arr
        } else if JSONPath.value(at: path, in: root) == nil {
            items = []
        } else {
            let log = StepLog(name: stepName, outcome: .failed, message: "数组路径「\(path)」不是数组", httpStatus: nil, durationMs: 0, detail: "上一个步骤的响应里找不到数组，或该路径不是数组。", depth: depth)
            state.logs.append(log)
            state.hadFailed = true
            return
        }

        let filterPath = step.filterPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !filterPath.isEmpty {
            let filterValue = TemplateEngine.render(step.filterValue, vars: env)
            items = items.filter { item in
                JSONPath.stringValue(JSONPath.value(at: filterPath, in: item)) == filterValue
            }
        }
        let limit = max(1, step.maxCount)
        if items.count > limit {
            items = Array(items.prefix(limit))
        }

        if items.isEmpty {
            let log = StepLog(name: stepName, outcome: .alreadyDone, message: "没有需要执行的任务", httpStatus: nil, durationMs: Int(Date().timeIntervalSince(loopStart) * 1000), detail: "", depth: depth)
            state.logs.append(log)
            state.hadAlready = true
            return
        }

        let itemKey = step.itemKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "item" : step.itemKey.trimmingCharacters(in: .whitespacesAndNewlines)
        var loopSuccess = 0
        var loopFailed = 0
        var loopAlready = 0

        for (index, item) in items.enumerated() {
            if state.stop { break }
            var scoped: [String: String] = [:]
            scoped[itemKey] = JSONPath.stringValue(item) ?? ""
            if let dict = item as? [String: Any] {
                for (k, v) in dict {
                    if let s = JSONPath.stringValue(v) { scoped["\(itemKey).\(k)"] = s }
                    if v is [String: Any] || v is [Any] {
                        JSONPath.flatten(v, prefix: "\(itemKey).\(k)", into: &scoped)
                    }
                }
            }
            state.scope = scoped
            let logsBefore = state.logs.count

            await executeSteps(step.children, client: client, state: state, depth: depth + 1)

            if state.logs.count > logsBefore {
                let newLogs = state.logs[logsBefore...]
                if newLogs.contains(where: { $0.outcome == .expired }) {
                    loopFailed += 1
                } else if newLogs.contains(where: { $0.outcome == .failed }) {
                    loopFailed += 1
                } else if newLogs.contains(where: { $0.outcome == .success }) {
                    loopSuccess += 1
                } else if newLogs.contains(where: { $0.outcome == .alreadyDone }) {
                    loopAlready += 1
                }
            }
            if step.delayAfterMs > 0 && index < items.count - 1 && !state.stop {
                try? await Task.sleep(nanoseconds: UInt64(max(0, step.delayAfterMs)) * 1_000_000)
            }
        }
        state.scope = [:]

        let loopOutcome: StepOutcome
        if state.hadExpired && state.stop {
            loopOutcome = .expired
        } else if loopFailed > 0 {
            loopOutcome = .failed
        } else if loopSuccess > 0 {
            loopOutcome = .success
        } else {
            loopOutcome = .alreadyDone
        }
        var parts: [String] = ["共 \(items.count) 项"]
        if loopSuccess > 0 { parts.append("成功 \(loopSuccess)") }
        if loopAlready > 0 { parts.append("已完成 \(loopAlready)") }
        if loopFailed > 0 { parts.append("失败 \(loopFailed)") }
        let log = StepLog(name: stepName, outcome: loopOutcome, message: parts.joined(separator: "，"), httpStatus: nil, durationMs: Int(Date().timeIntervalSince(loopStart) * 1000), detail: "", depth: depth, highlight: false)
        state.logs.append(log)

        if step.delayAfterMs > 0 && !state.stop {
            try? await Task.sleep(nanoseconds: UInt64(max(0, step.delayAfterMs)) * 1_000_000)
        }
    }

    // MARK: - 辅助

    static func extractValue(_ ex: Extractor, ctx: RuleContext) -> String? {
        let p = ex.path.trimmingCharacters(in: .whitespacesAndNewlines)
        if p.isEmpty { return nil }
        let lower = p.lowercased()
        if lower.hasPrefix("regex:") {
            let pattern = String(p.dropFirst(6))
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return nil }
            let ns = ctx.rawBody as NSString
            guard let m = regex.firstMatch(in: ctx.rawBody, range: NSRange(location: 0, length: ns.length)) else { return nil }
            if m.numberOfRanges > 1, m.range(at: 1).location != NSNotFound, let r = Range(m.range(at: 1), in: ctx.rawBody) {
                return String(ctx.rawBody[r])
            }
            if let r = Range(m.range, in: ctx.rawBody) {
                return String(ctx.rawBody[r])
            }
            return nil
        }
        if lower.hasPrefix("header:") {
            let name = String(p.dropFirst(7)).trimmingCharacters(in: .whitespaces).lowercased()
            return ctx.headers[name]
        }
        return RuleEngine.fieldString(path: p, in: ctx)
    }

    static func logDetail(res: HTTPResult, extracted: [String]) -> String {
        var parts: [String] = []
        if let err = res.error {
            parts.append("网络错误：\(err)")
        } else {
            parts.append("HTTP \(res.statusCode)")
        }
        if !extracted.isEmpty {
            parts.append("提取变量：\n" + extracted.joined(separator: "\n"))
        }
        let body = res.bodyText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !body.isEmpty {
            parts.append("响应内容：\n" + String(body.prefix(3000)))
        }
        return parts.joined(separator: "\n\n")
    }

    static func matchesAny(text: String, keywords: [String]) -> Bool {
        for k in keywords where text.range(of: k, options: [.caseInsensitive]) != nil {
            return true
        }
        return false
    }
}
