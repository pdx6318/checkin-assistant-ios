import Foundation
import UserNotifications

extension Notification.Name {
    static let checkinOpenProject = Notification.Name("checkinOpenProject")
}

/// 本地通知：每日定时提醒、签到结果、凭证到期前提醒
final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()

    private let center = UNUserNotificationCenter.current()
    private override init() {
        super.init()
        center.delegate = self
    }

    func prepare() {
        let c = UNUserNotificationCenter.current()
        c.getNotificationSettings { settings in
            if settings.authorizationStatus == .notDetermined {
                c.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
            }
        }
    }

    func requestAuthorization() async -> Bool {
        do {
            return try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            return false
        }
    }

    /// 每日定时通知（到点提醒；点开会自动补跑当天任务）
    func rescheduleDaily(for project: CheckinProject) {
        let id = "daily-\(project.id.uuidString)"
        center.removePendingNotificationRequests(withIdentifiers: [id])
        guard project.enabled, project.schedule.enabled else { return }
        var comps = DateComponents()
        comps.hour = max(0, min(23, project.schedule.hour))
        comps.minute = max(0, min(59, project.schedule.minute))
        let content = UNMutableNotificationContent()
        content.title = "⏰ \(project.name) 该签到啦"
        content.body = "点开签到小助手，会自动运行今天还没完成的签到。"
        content.sound = .default
        content.userInfo = ["projectID": project.id.uuidString]
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    /// 凭证到期提醒：到期前 24 小时 + 到期时各一条
    func rescheduleExpiry(for project: CheckinProject, now: Date = Date()) {
        let prefix = "expire-\(project.id.uuidString)"
        center.removePendingNotificationRequests(withIdentifiers: [prefix + "-warn", prefix + "-at"])
        guard let exp = project.credential.expiresAt, exp > now else { return }
        let warnAt = exp.addingTimeInterval(-24 * 3600)
        if warnAt > now {
            addExpiryNotification(id: prefix + "-warn", at: warnAt,
                                  title: "⚠️ \(project.name) 凭证即将过期",
                                  body: "预计 \(DisplayFormat.short(exp)) 过期，请提前打开网页重新获取。")
        }
        addExpiryNotification(id: prefix + "-at", at: exp,
                              title: "🔑 \(project.name) 凭证已过期",
                              body: "请打开签到小助手，重新获取 Cookie / Token。")
    }

    private func addExpiryNotification(id: String, at date: Date, title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    /// 立即发送运行结果通知（失败 / 过期 / 部分成功，以及非手动触发的成功）
    func sendResultNotification(project: CheckinProject, summary: RunSummary) {
        let content = UNMutableNotificationContent()
        content.title = "\(summary.status.emoji) \(project.name) · \(summary.status.title)"
        content.body = summary.headline.isEmpty ? "点击查看详情" : String(summary.headline.prefix(180))
        content.sound = (summary.status == .failed || summary.status == .expired) ? .default : nil
        content.userInfo = ["projectID": project.id.uuidString]
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 0.4, repeats: false)
        let id = "result-\(project.id.uuidString)-\(Int(Date().timeIntervalSince1970 * 1000))"
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    func cancelProject(_ id: UUID) {
        let prefix = id.uuidString
        let ids = ["daily-\(prefix)", "expire-\(prefix)-warn", "expire-\(prefix)-at"]
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }

    // MARK: - UNUserNotificationCenterDelegate

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if let idString = response.notification.request.content.userInfo["projectID"] as? String,
           let id = UUID(uuidString: idString) {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .checkinOpenProject, object: id.uuidString)
            }
        }
        completionHandler()
    }
}
