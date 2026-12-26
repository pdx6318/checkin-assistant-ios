import Foundation

enum DisplayFormat {
    static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static let dateTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    static let shortFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()

    static let todayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 EEEE"
        return f
    }()

    static func dateTime(_ date: Date) -> String { dateTimeFormatter.string(from: date) }
    static func short(_ date: Date) -> String { shortFormatter.string(from: date) }
    static func today(_ date: Date) -> String { todayFormatter.string(from: date) }

    static func relative(_ date: Date, now: Date = Date()) -> String {
        let dt = now.timeIntervalSince(date)
        if dt < 0 { return short(date) }
        if dt < 60 { return "刚刚" }
        if dt < 3600 { return "\(Int(dt / 60)) 分钟前" }
        if dt < 86400 { return "\(Int(dt / 3600)) 小时前" }
        if dt < 86400 * 2 { return "昨天" }
        return short(date)
    }

    static func duration(_ ms: Int) -> String {
        if ms < 1000 { return "\(ms) ms" }
        return String(format: "%.1f 秒", Double(ms) / 1000.0)
    }

    static func triggerTitle(_ trigger: String) -> String {
        switch trigger {
        case "scheduled": return "定时触发"
        case "background": return "后台触发"
        case "foreground": return "回前台补跑"
        default: return "手动运行"
        }
    }
}
