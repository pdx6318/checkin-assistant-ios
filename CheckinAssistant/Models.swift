import Foundation

// MARK: - 基础枚举

/// 运行引擎：可视化步骤（通用配置） 或 兼容圈X 的 JS 脚本
enum EngineType: String, Codable, CaseIterable, Identifiable {
    case pipeline
    case script

    var id: String { rawValue }
    var title: String {
        switch self {
        case .pipeline: return "可视化步骤"
        case .script: return "JS 脚本"
        }
    }
    var subtitle: String {
        switch self {
        case .pipeline: return "像搭积木一样配置 HTTP 请求、循环任务和结果判定"
        case .script: return "直接粘贴圈X签到脚本，内置 $task.fetch / $notify / $prefs / $done"
        }
    }
}

enum StepKind: String, Codable, CaseIterable, Identifiable {
    case http
    case forEach

    var id: String { rawValue }
    var title: String {
        switch self {
        case .http: return "HTTP 请求"
        case .forEach: return "循环任务"
        }
    }
}

enum CompareOp: String, Codable, CaseIterable, Identifiable {
    case equals, notEquals, contains, notContains, regex, exists, notExists, truthy, gt, lt

    var id: String { rawValue }

    var title: String {
        switch self {
        case .equals: return "等于"
        case .notEquals: return "不等于"
        case .contains: return "包含"
        case .notContains: return "不包含"
        case .regex: return "正则匹配"
        case .exists: return "存在"
        case .notExists: return "不存在"
        case .truthy: return "为真"
        case .gt: return "大于"
        case .lt: return "小于"
        }
    }

    var needsValue: Bool {
        switch self {
        case .exists, .notExists, .truthy: return false
        default: return true
        }
    }
}

enum StepOutcome: String, Codable {
    case success, alreadyDone, failed, expired

    var title: String {
        switch self {
        case .success: return "成功"
        case .alreadyDone: return "已完成"
        case .failed: return "失败"
        case .expired: return "凭证过期"
        }
    }

    var mark: String {
        switch self {
        case .success: return "✅"
        case .alreadyDone: return "☑️"
        case .failed: return "❌"
        case .expired: return "🔑"
        }
    }
}

enum RunStatus: String, Codable {
    case success, alreadyDone, partial, failed, expired, missingCredential

    var title: String {
        switch self {
        case .success: return "成功"
        case .alreadyDone: return "已完成"
        case .partial: return "部分成功"
        case .failed: return "失败"
        case .expired: return "凭证过期"
        case .missingCredential: return "待配置"
        }
    }

    var emoji: String {
        switch self {
        case .success: return "✅"
        case .alreadyDone: return "☑️"
        case .partial: return "⚠️"
        case .failed: return "❌"
        case .expired: return "🔑"
        case .missingCredential: return "🔒"
        }
    }
}

// MARK: - 可容错解码的小工具（字段缺失时使用默认值，方便以后加字段 / 导入旧配置）

extension KeyedDecodingContainer {
    func val<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? fallback
    }

    func opt<T: Decodable>(_ key: Key) -> T? {
        (try? decodeIfPresent(T.self, forKey: key)) ?? nil
    }
}

// MARK: - 模型

struct KeyValue: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    var key: String = ""
    var value: String = ""

    enum CodingKeys: String, CodingKey { case id, key, value }

    init(id: UUID = UUID(), key: String = "", value: String = "") {
        self.id = id
        self.key = key
        self.value = value
    }
}

extension KeyValue {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.val(.id, UUID())
        key = c.val(.key, "")
        value = c.val(.value, "")
    }
}

struct Variable: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    var key: String = ""
    var value: String = ""
    var note: String = ""

    enum CodingKeys: String, CodingKey { case id, key, value, note }

    init(id: UUID = UUID(), key: String = "", value: String = "", note: String = "") {
        self.id = id
        self.key = key
        self.value = value
        self.note = note
    }
}

extension Variable {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.val(.id, UUID())
        key = c.val(.key, "")
        value = c.val(.value, "")
        note = c.val(.note, "")
    }
}

/// 从响应中提取变量。
/// path 支持：JSON 路径（data.token）、regex:正则（取第一捕获组）、header:响应头名
struct Extractor: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    var name: String = ""
    var path: String = ""

    enum CodingKeys: String, CodingKey { case id, name, path }

    init(id: UUID = UUID(), name: String = "", path: String = "") {
        self.id = id
        self.name = name
        self.path = path
    }
}

extension Extractor {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.val(.id, UUID())
        name = c.val(.name, "")
        path = c.val(.path, "")
    }
}

/// 单条判定条件。path 支持：普通 JSON 路径、$raw（原始响应文本）、$status（HTTP 状态码）、header.xxx（响应头）
struct Condition: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    var path: String = ""
    var op: CompareOp = .equals
    var value: String = ""

    enum CodingKeys: String, CodingKey { case id, path, op, value }

    init(id: UUID = UUID(), path: String = "", op: CompareOp = .equals, value: String = "") {
        self.id = id
        self.path = path
        self.op = op
        self.value = value
    }
}

extension Condition {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.val(.id, UUID())
        path = c.val(.path, "")
        op = c.val(.op, .equals)
        value = c.val(.value, "")
    }
}

struct StepRules: Codable, Hashable {
    var success: [Condition] = []
    var alreadyDone: [Condition] = []
    var expired: [Condition] = []
    var messagePaths: [String] = ["message", "msg"]
    var successTemplate: String = ""
    var alreadyTemplate: String = ""
    var failureTemplate: String = ""
    /// 该步骤的成功文案是否作为整个项目的“主标题”候选（登录等准备步骤可关掉）
    var headline: Bool = true

    enum CodingKeys: String, CodingKey {
        case success, alreadyDone, expired, messagePaths, successTemplate, alreadyTemplate, failureTemplate, headline
    }

    init(success: [Condition] = [], alreadyDone: [Condition] = [], expired: [Condition] = [],
         messagePaths: [String] = ["message", "msg"], successTemplate: String = "",
         alreadyTemplate: String = "", failureTemplate: String = "", headline: Bool = true) {
        self.success = success
        self.alreadyDone = alreadyDone
        self.expired = expired
        self.messagePaths = messagePaths
        self.successTemplate = successTemplate
        self.alreadyTemplate = alreadyTemplate
        self.failureTemplate = failureTemplate
        self.headline = headline
    }
}

extension StepRules {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        success = c.val(.success, [])
        alreadyDone = c.val(.alreadyDone, [])
        expired = c.val(.expired, [])
        messagePaths = c.val(.messagePaths, ["message", "msg"])
        successTemplate = c.val(.successTemplate, "")
        alreadyTemplate = c.val(.alreadyTemplate, "")
        failureTemplate = c.val(.failureTemplate, "")
        headline = c.val(.headline, true)
    }
}

/// 一个执行步骤。kind == .http 是 HTTP 请求；kind == .forEach 是循环任务（遍历上一个响应的数组，逐个执行 children）。
struct ActionStep: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    var kind: StepKind = .http
    var name: String = ""
    var method: String = "POST"
    var url: String = ""
    var headers: [KeyValue] = []
    var body: String = ""
    var delayAfterMs: Int = 0
    var captureCookies: Bool = false
    var cookieVariable: String = "cookie"
    // forEach 专用
    var arrayPath: String = "data"
    var filterPath: String = ""
    var filterValue: String = ""
    var itemKey: String = "item"
    var maxCount: Int = 30
    var continueOnFailure: Bool = false
    var children: [ActionStep] = []
    var extractors: [Extractor] = []
    var rules: StepRules = StepRules()

    enum CodingKeys: String, CodingKey {
        case id, kind, name, method, url, headers, body, delayAfterMs, captureCookies, cookieVariable
        case arrayPath, filterPath, filterValue, itemKey, maxCount, continueOnFailure, children, extractors, rules
    }
}

extension ActionStep {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.val(.id, UUID())
        kind = c.val(.kind, .http)
        name = c.val(.name, "")
        method = c.val(.method, "POST")
        url = c.val(.url, "")
        headers = c.val(.headers, [])
        body = c.val(.body, "")
        delayAfterMs = c.val(.delayAfterMs, 0)
        captureCookies = c.val(.captureCookies, false)
        cookieVariable = c.val(.cookieVariable, "cookie")
        arrayPath = c.val(.arrayPath, "data")
        filterPath = c.val(.filterPath, "")
        filterValue = c.val(.filterValue, "")
        itemKey = c.val(.itemKey, "item")
        maxCount = c.val(.maxCount, 30)
        continueOnFailure = c.val(.continueOnFailure, false)
        children = c.val(.children, [])
        extractors = c.val(.extractors, [])
        rules = c.val(.rules, StepRules())
    }
}

struct Schedule: Codable, Hashable {
    var enabled: Bool = false
    var hour: Int = 8
    var minute: Int = 0

    enum CodingKeys: String, CodingKey { case enabled, hour, minute }

    init(enabled: Bool = false, hour: Int = 8, minute: Int = 0) {
        self.enabled = enabled
        self.hour = hour
        self.minute = minute
    }
}

extension Schedule {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = c.val(.enabled, false)
        hour = c.val(.hour, 8)
        minute = c.val(.minute, 0)
    }
}

/// 网页取 Cookie 配置：打开指定网页，用户登录后从 WKWebView 的 Cookie 仓库抓取并保存
struct WebCaptureConfig: Codable, Hashable {
    var enabled: Bool = false
    var url: String = ""
    var variableName: String = "cookie"
    /// 非空时：当这些名字的 Cookie 全部出现，自动保存并关闭网页
    var autoCookieNames: [String] = []
    /// 可选：只保留域名包含该字符串的 Cookie；留空则按网页 host 自动匹配
    var domainFilter: String = ""

    enum CodingKeys: String, CodingKey { case enabled, url, variableName, autoCookieNames, domainFilter }

    init(enabled: Bool = false, url: String = "", variableName: String = "cookie",
         autoCookieNames: [String] = [], domainFilter: String = "") {
        self.enabled = enabled
        self.url = url
        self.variableName = variableName
        self.autoCookieNames = autoCookieNames
        self.domainFilter = domainFilter
    }
}

extension WebCaptureConfig {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = c.val(.enabled, false)
        url = c.val(.url, "")
        variableName = c.val(.variableName, "cookie")
        autoCookieNames = c.val(.autoCookieNames, [])
        domainFilter = c.val(.domainFilter, "")
    }
}

struct CredentialState: Codable, Hashable {
    /// 存放 Cookie / Token 的变量名
    var variableName: String = "cookie"
    /// 为 true 时：变量为空或已过期会直接拦截运行并提醒
    var required: Bool = false
    var capturedAt: Date? = nil
    var expiresAt: Date? = nil
    var expiredFlag: Bool = false
    var lastReason: String = ""

    enum CodingKeys: String, CodingKey { case variableName, required, capturedAt, expiresAt, expiredFlag, lastReason }

    init(variableName: String = "cookie", required: Bool = false, capturedAt: Date? = nil,
         expiresAt: Date? = nil, expiredFlag: Bool = false, lastReason: String = "") {
        self.variableName = variableName
        self.required = required
        self.capturedAt = capturedAt
        self.expiresAt = expiresAt
        self.expiredFlag = expiredFlag
        self.lastReason = lastReason
    }
}

extension CredentialState {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        variableName = c.val(.variableName, "cookie")
        required = c.val(.required, false)
        capturedAt = c.opt(.capturedAt)
        expiresAt = c.opt(.expiresAt)
        expiredFlag = c.val(.expiredFlag, false)
        lastReason = c.val(.lastReason, "")
    }
}

struct StepLog: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    var name: String = ""
    var outcome: StepOutcome = .success
    var message: String = ""
    var httpStatus: Int? = nil
    var durationMs: Int = 0
    var detail: String = ""
    var depth: Int = 0
    /// 是否参与项目主标题候选
    var highlight: Bool = true

    enum CodingKeys: String, CodingKey { case id, name, outcome, message, httpStatus, durationMs, detail, depth, highlight }

    init(id: UUID = UUID(), name: String = "", outcome: StepOutcome = .success, message: String = "",
         httpStatus: Int? = nil, durationMs: Int = 0, detail: String = "", depth: Int = 0, highlight: Bool = true) {
        self.id = id
        self.name = name
        self.outcome = outcome
        self.message = message
        self.httpStatus = httpStatus
        self.durationMs = durationMs
        self.detail = detail
        self.depth = depth
        self.highlight = highlight
    }
}

extension StepLog {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.val(.id, UUID())
        name = c.val(.name, "")
        outcome = c.val(.outcome, .success)
        message = c.val(.message, "")
        httpStatus = c.opt(.httpStatus)
        durationMs = c.val(.durationMs, 0)
        detail = c.val(.detail, "")
        depth = c.val(.depth, 0)
        highlight = c.val(.highlight, true)
    }
}

struct RunSummary: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    var date: Date = Date()
    var status: RunStatus = .success
    var headline: String = ""
    var detail: String = ""
    var durationMs: Int = 0
    var trigger: String = "manual"
    var stepLogs: [StepLog] = []

    enum CodingKeys: String, CodingKey { case id, date, status, headline, detail, durationMs, trigger, stepLogs }

    init(id: UUID = UUID(), date: Date = Date(), status: RunStatus = .success, headline: String = "",
         detail: String = "", durationMs: Int = 0, trigger: String = "manual", stepLogs: [StepLog] = []) {
        self.id = id
        self.date = date
        self.status = status
        self.headline = headline
        self.detail = detail
        self.durationMs = durationMs
        self.trigger = trigger
        self.stepLogs = stepLogs
    }
}

extension RunSummary {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.val(.id, UUID())
        date = c.val(.date, Date())
        status = c.val(.status, .success)
        headline = c.val(.headline, "")
        detail = c.val(.detail, "")
        durationMs = c.val(.durationMs, 0)
        var t = c.val(.trigger, "manual")
        if t == "schedule" { t = "scheduled" }
        trigger = t
        stepLogs = c.val(.stepLogs, [])
    }
}

struct CheckinProject: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    var name: String = ""
    var emoji: String = "📅"
    var notes: String = ""
    var enabled: Bool = true
    var engine: EngineType = .pipeline
    var variables: [Variable] = []
    var steps: [ActionStep] = []
    var script: String = ""
    var schedule: Schedule = Schedule()
    var webCapture: WebCaptureConfig = WebCaptureConfig()
    var credential: CredentialState = CredentialState()
    var allowInsecureTLS: Bool = false
    var createdAt: Date = Date()
    var lastRun: RunSummary? = nil
    var history: [RunSummary] = []

    enum CodingKeys: String, CodingKey {
        case id, name, emoji, notes, enabled, engine, variables, steps, script, schedule, webCapture, credential, allowInsecureTLS, createdAt, lastRun, history
    }
}

extension CheckinProject {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.val(.id, UUID())
        name = c.val(.name, "")
        emoji = c.val(.emoji, "📅")
        notes = c.val(.notes, "")
        enabled = c.val(.enabled, true)
        engine = c.val(.engine, .pipeline)
        variables = c.val(.variables, [])
        steps = c.val(.steps, [])
        script = c.val(.script, "")
        schedule = c.val(.schedule, Schedule())
        webCapture = c.val(.webCapture, WebCaptureConfig())
        credential = c.val(.credential, CredentialState())
        allowInsecureTLS = c.val(.allowInsecureTLS, false)
        createdAt = c.val(.createdAt, Date())
        lastRun = c.opt(.lastRun)
        history = c.val(.history, [])
    }
}

// MARK: - 凭证状态与业务判断（纯逻辑，方便单测）

enum CredentialStatus: Equatable {
    case ok
    case none
    case missing
    case expiringSoon(Date)
    case expired
}

func credentialValue(of project: CheckinProject) -> String {
    let key = project.credential.variableName
    return (project.variables.first(where: { $0.key == key })?.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
}

func credentialStatus(of project: CheckinProject, now: Date = Date()) -> CredentialStatus {
    let value = credentialValue(of: project)
    if value.isEmpty {
        return project.credential.required ? .missing : .none
    }
    if project.credential.expiredFlag { return .expired }
    if let exp = project.credential.expiresAt {
        if exp <= now { return .expired }
        if exp <= now.addingTimeInterval(24 * 3600) { return .expiringSoon(exp) }
    }
    return .ok
}

func credentialWarningText(of project: CheckinProject, now: Date = Date()) -> String? {
    switch credentialStatus(of: project, now: now) {
    case .missing:
        return "尚未配置「\(project.credential.variableName)」，点开填写或网页获取"
    case .expired:
        return "凭证已过期，请重新获取「\(project.credential.variableName)」"
    case .expiringSoon(let date):
        return "凭证将于 \(DisplayFormat.short(date)) 过期，请提前更新"
    case .ok, .none:
        return nil
    }
}

enum CredentialHeuristics {
    static let expiredKeywords = [
        "登录已过期", "登录过期", "登录失效", "重新登录", "请先登录", "未登录",
        "token 失效", "token失效", "token已过期", "token 过期", "token过期", "token expired", "invalid token",
        "cookie已过期", "cookie 已过期", "凭证过期", "凭证已过期", "授权已过期", "授权过期", "会话已过期", "session expired"
    ]
    static let failureKeywords = ["❌", "失败", "出错", "错误", "异常"]
    static let alreadyKeywords = ["已签到", "已完成", "已经签到", "今日已签", "重复签到", "已经完成"]
}
