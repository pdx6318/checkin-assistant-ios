import Foundation
import BackgroundTasks

/// 后台刷新（BGAppRefreshTask）：iOS 只在系统愿意给机会时调用，不能保证准点。
/// 真正的准点提醒靠本地通知；App 回到前台 / 从通知点开时也会补跑当天未运行的任务。
final class BackgroundScheduler {
    static let shared = BackgroundScheduler()
    static let taskID = "com.pdx6318.checkinassistant.refresh"
    private var registered = false

    private init() {}

    func register() {
        guard !registered else { return }
        registered = true
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.taskID, using: nil) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            self.handle(refreshTask)
        }
    }

    private func handle(_ task: BGAppRefreshTask) {
        // 先安排下一次，避免本次失败后不再触发
        Task { @MainActor in
            BackgroundScheduler.shared.scheduleNextRefresh(projects: AppStore.shared.projects)
        }
        let work = Task { @MainActor in
            _ = await AppStore.shared.runDueProjects(trigger: "background")
            task.setTaskCompleted(success: true)
        }
        task.expirationHandler = {
            work.cancel()
        }
    }

    /// 找出下一个最近的定时时间点，向系统申请到点后唤醒
    func scheduleNextRefresh(projects: [CheckinProject]) {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskID)
        let candidates = projects.filter { $0.enabled && $0.schedule.enabled }
        guard !candidates.isEmpty else { return }
        let now = Date()
        let cal = Calendar.current
        var earliest: Date? = nil
        for p in candidates {
            var comps = cal.dateComponents([.year, .month, .day], from: now)
            comps.hour = max(0, min(23, p.schedule.hour))
            comps.minute = max(0, min(59, p.schedule.minute))
            comps.second = 0
            var next = cal.date(from: comps) ?? now.addingTimeInterval(3600)
            let ranToday = p.lastRun.map { cal.isDate($0.date, inSameDayAs: now) } ?? false
            if ranToday || next <= now {
                next = cal.date(byAdding: .day, value: 1, to: next) ?? next.addingTimeInterval(86400)
            }
            if earliest == nil || next < earliest! {
                earliest = next
            }
        }
        let request = BGAppRefreshTaskRequest(identifier: Self.taskID)
        request.earliestBeginDate = earliest ?? now.addingTimeInterval(3600)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // 模拟器 / 用户关闭后台刷新时会失败，忽略即可
        }
    }
}
