import Foundation
import Combine
import UIKit

struct TodayStats {
    var total = 0
    var done = 0
    var success = 0
    var already = 0
    var failed = 0
    var partial = 0
    var pending = 0
    var issues = 0

    var progress: Double {
        guard total > 0 else { return 0 }
        return min(1, Double(done) / Double(total))
    }

    var progressText: String {
        "\(done)/\(total)"
    }

    var headline: String {
        if total == 0 { return "今天还没有签到任务" }
        if done == 0 { return "今天还有 \(pending) 个任务待签到" }
        if done >= total && failed == 0 && partial == 0 { return "今日签到全部完成 🎉" }
        if failed + partial > 0 { return "今日还有 \(failed + partial) 个任务需要处理" }
        return "今日已完成 \(done) 个，还剩 \(pending) 个"
    }
}

@MainActor
final class AppStore: ObservableObject {
    static let shared = AppStore()

    @Published var projects: [CheckinProject] = [] {
        didSet {
            // 保持排序索引与数组顺序一致（轻量操作）
        }
    }
    @Published var runningIDs: Set<UUID> = []
    @Published var toast: String? = nil
    @Published var schedulerEnabled: Bool {
        didSet {
            UserDefaults.standard.set(schedulerEnabled, forKey: "schedulerEnabled")
            syncSchedulesSoon()
        }
    }
    @Published var notifyOnResult: Bool {
        didSet {
            UserDefaults.standard.set(notifyOnResult, forKey: "notifyOnResult")
        }
    }

    private let engine = CheckinEngine()
    private var saveWork: DispatchWorkItem?
    private var syncWork: DispatchWorkItem?
    private var toastWork: DispatchWorkItem?

    private init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "schedulerEnabled") == nil {
            schedulerEnabled = true
        } else {
            schedulerEnabled = defaults.bool(forKey: "schedulerEnabled")
        }
        if defaults.object(forKey: "notifyOnResult") == nil {
            notifyOnResult = true
        } else {
            notifyOnResult = defaults.bool(forKey: "notifyOnResult")
        }
        projects = ProjectFile.load()
    }

    // MARK: - 读取

    func project(id: UUID) -> CheckinProject? {
        projects.first(where: { $0.id == id })
    }

    // MARK: - 增删改

    func add(_ project: CheckinProject) {
        var p = project
        if p.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            p.name = "新签到项目"
        }
        projects.append(p)
        saveNow()
        syncSchedulesSoon()
    }

    func update(_ project: CheckinProject) {
        guard let idx = projects.firstIndex(where: { $0.id == project.id }) else { return }
        projects[idx] = project
        saveSoon()
        syncSchedulesSoon()
    }

    func delete(ids: Set<UUID>) {
        projects.removeAll { ids.contains($0.id) }
        for id in ids {
            NotificationManager.shared.cancelProject(id)
        }
        saveNow()
        syncSchedulesSoon()
    }

    func duplicate(_ project: CheckinProject) {
        var copy = project
        copy.id = UUID()
        copy.name = project.name + " 副本"
        copy.createdAt = Date()
        copy.lastRun = nil
        copy.history = []
        projects.append(copy)
        saveNow()
        syncSchedulesSoon()
    }

    func move(from source: IndexSet, to destination: Int) {
        var list = projects
        let moving = source.sorted().map { list[$0] }
        for idx in source.sorted(by: >) {
            list.remove(at: idx)
        }
        var dest = destination
        for idx in source.sorted() where idx < destination {
            dest -= 1
        }
        dest = max(0, min(list.count, dest))
        for (offset, item) in moving.enumerated() {
            list.insert(item, at: min(list.count, dest + offset))
        }
        projects = list
        saveNow()
    }

    // MARK: - 持久化（防抖）

    func saveNow() {
        saveWork?.cancel()
        saveWork = nil
        ProjectFile.save(projects)
    }

    func saveSoon() {
        saveWork?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.saveNow() }
        }
        saveWork = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: item)
    }

    func syncSchedulesSoon() {
        syncWork?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.syncSchedules() }
        }
        syncWork = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: item)
    }

    func showToast(_ text: String) {
        toast = text
        toastWork?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                if self?.toast == text { self?.toast = nil }
            }
        }
        toastWork = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: item)
    }

    // MARK: - 通知与后台调度

    func handleLaunch() {
        NotificationManager.shared.prepare()
        syncSchedules()
    }

    func handleForeground() async {
        NotificationManager.shared.prepare()
        syncSchedules()
        _ = await runDueProjects(trigger: "foreground")
    }

    func syncSchedules() {
        let manager = NotificationManager.shared
        for p in projects {
            if schedulerEnabled {
                manager.rescheduleDaily(for: p)
            } else {
                manager.cancelProject(p.id)
                if p.schedule.enabled {
                    // 仅保留到期提醒
                    manager.rescheduleExpiry(for: p)
                }
            }
            if schedulerEnabled {
                manager.rescheduleExpiry(for: p)
            }
        }
        BackgroundScheduler.shared.scheduleNextRefresh(projects: projects)
    }

    // MARK: - 剪贴板抓包识别

    @Published var clipboardCandidate: ClipboardCandidate? = nil

    /// 启动 / 切回前台时检查剪贴板：每次复制只读一次，识别出请求就在首页弹出提示条
    func checkClipboardIfNeeded() {
        let pb = UIPasteboard.general
        guard pb.hasStrings else { return }
        let count = pb.changeCount
        let key = "clipboard.lastHandledChangeCount"
        if UserDefaults.standard.object(forKey: key) != nil, UserDefaults.standard.integer(forKey: key) == count { return }
        UserDefaults.standard.set(count, forKey: key)
        guard let s = pb.string, !s.isEmpty, let result = CurlImporter.analyze(s) else { return }
        let host = CurlImporter.host(of: result.step.url)
        var match: CheckinProject? = nil
        if !host.isEmpty {
            match = projects.first { p in
                p.steps.contains { CurlImporter.host(of: $0.url) == host }
            }
        }
        clipboardCandidate = ClipboardCandidate(
            text: s,
            method: result.step.method,
            displayURL: result.displayURL,
            projectName: result.suggestedName,
            variables: result.variables,
            credentialVariable: result.credentialVariable,
            matchedProjectID: match?.id,
            matchedProjectName: match?.name,
            result: result
        )
    }

    func dismissClipboardCandidate() {
        clipboardCandidate = nil
    }

    /// 用新抓包更新已有项目的变量与凭证
    func mergeCaptured(_ vars: [Variable], credentialKey: String, into projectID: UUID) {
        guard var p = project(id: projectID) else { return }
        p.mergeCaptured(vars, credentialKey: credentialKey)
        update(p)
        saveNow()
    }

    // MARK: - 运行

    func run(projectID: UUID, trigger: String = "manual") async {
        guard !runningIDs.contains(projectID), let current = project(id: projectID) else { return }
        runningIDs.insert(projectID)
        let result = await engine.run(project: current, trigger: trigger)
        runningIDs.remove(projectID)
        apply(result, to: projectID, trigger: trigger)
    }

    func runAll() async {
        for p in projects where p.enabled {
            await run(projectID: p.id, trigger: "manual")
        }
    }

    func shouldRunToday(_ project: CheckinProject, now: Date = Date()) -> Bool {
        guard project.enabled, project.schedule.enabled else { return false }
        let cal = Calendar.current
        var comps = cal.dateComponents([.year, .month, .day], from: now)
        comps.hour = max(0, min(23, project.schedule.hour))
        comps.minute = max(0, min(59, project.schedule.minute))
        comps.second = 0
        guard let scheduled = cal.date(from: comps) else { return false }
        if now < scheduled { return false }
        if let last = project.lastRun, cal.isDate(last.date, inSameDayAs: now) { return false }
        return true
    }

    @discardableResult
    func runDueProjects(trigger: String = "scheduled") async -> Int {
        let now = Date()
        let due = projects.filter { shouldRunToday($0, now: now) }
        for p in due {
            await run(projectID: p.id, trigger: trigger)
        }
        syncSchedules()
        return due.count
    }

    private func apply(_ result: RunResult, to projectID: UUID, trigger: String) {
        guard let idx = projects.firstIndex(where: { $0.id == projectID }) else { return }
        var p = projects[idx]
        let oldVars = CheckinEngine.variableDict(p.variables)
        let credVar = p.credential.variableName

        for (key, value) in result.variables {
            if let vi = p.variables.firstIndex(where: { $0.key == key }) {
                p.variables[vi].value = value
            } else if !key.isEmpty {
                let note = (key == credVar || key == "cookie") ? "自动获取" : "自动提取"
                p.variables.append(Variable(key: key, value: value, note: note))
            }
            if key == credVar, !value.isEmpty, oldVars[key] != value, result.summary.status != .expired {
                p.credential.expiredFlag = false
                p.credential.lastReason = ""
            }
        }

        if var cred = result.credential {
            updateCredentialExpiry(&cred, vars: result.variables, now: Date())
            p.credential = cred
        }
        // 凭证变量在结果中被清空 / 未配置时同步状态
        if p.credential.required, credentialValue(of: p).isEmpty, result.summary.status == .missingCredential {
            p.credential.expiredFlag = false
            p.credential.lastReason = ""
        }

        p.lastRun = result.summary
        p.history.insert(result.summary, at: 0)
        if p.history.count > 30 {
            p.history.removeLast(p.history.count - 30)
        }
        projects[idx] = p
        saveSoon()
        syncSchedulesSoon()

        let s = result.summary
        let shouldNotify: Bool
        switch s.status {
        case .failed, .expired, .partial, .missingCredential:
            shouldNotify = notifyOnResult
        case .success, .alreadyDone:
            shouldNotify = notifyOnResult && trigger != "manual"
        }
        if shouldNotify {
            NotificationManager.shared.sendResultNotification(project: p, summary: s)
        }
    }

    // MARK: - 首页统计

    func todayStats(now: Date = Date()) -> TodayStats {
        let cal = Calendar.current
        var stats = TodayStats()
        for p in projects where p.enabled {
            stats.total += 1
            if let last = p.lastRun, cal.isDate(last.date, inSameDayAs: now) {
                stats.done += 1
                switch last.status {
                case .success: stats.success += 1
                case .alreadyDone: stats.already += 1
                case .partial: stats.partial += 1
                case .failed, .missingCredential: stats.failed += 1
                case .expired: stats.failed += 1
                }
            } else {
                stats.pending += 1
            }
            switch credentialStatus(of: p, now: now) {
            case .expired, .missing:
                stats.issues += 1
            default:
                break
            }
        }
        return stats
    }
}
