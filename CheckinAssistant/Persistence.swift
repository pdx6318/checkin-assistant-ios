import Foundation

/// 本地持久化：Application Support/CheckinAssistant/projects.json
enum ProjectFile {
    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    static func directory() -> URL {
        let fm = FileManager.default
        let base = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)) ?? fm.temporaryDirectory
        let dir = base.appendingPathComponent("CheckinAssistant", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    static func fileURL() -> URL {
        directory().appendingPathComponent("projects.json")
    }

    static func load(from url: URL? = nil) -> [CheckinProject] {
        let target = url ?? fileURL()
        guard let data = try? Data(contentsOf: target) else { return [] }
        if let list = try? decoder.decode([CheckinProject].self, from: data) {
            return list
        }
        return []
    }

    @discardableResult
    static func save(_ projects: [CheckinProject], to url: URL? = nil) -> Bool {
        let target = url ?? fileURL()
        guard let data = try? encoder.encode(projects) else { return false }
        do {
            try data.write(to: target, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}

enum TransferError: LocalizedError {
    case invalidJSON

    var errorDescription: String? {
        switch self {
        case .invalidJSON: return "不是有效的项目配置 JSON"
        }
    }
}

/// 导入 / 导出（备份、分享给别人、以后新增项目可直接粘贴 JSON）
enum ProjectTransfer {
    struct ExportFile: Codable {
        var version: Int = 1
        var exportedAt: Date = Date()
        var projects: [CheckinProject] = []
    }

    static func exportJSON(_ projects: [CheckinProject]) -> String {
        let wrapper = ExportFile(version: 1, exportedAt: Date(), projects: projects)
        guard let data = try? ProjectFile.encoder.encode(wrapper),
              let text = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return text
    }

    static func decode(_ text: String) -> Result<[CheckinProject], Error> {
        guard let data = text.data(using: .utf8), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .failure(TransferError.invalidJSON)
        }
        if let wrapper = try? ProjectFile.decoder.decode(ExportFile.self, from: data) {
            return .success(wrapper.projects.map(refreshed))
        }
        if let list = try? ProjectFile.decoder.decode([CheckinProject].self, from: data) {
            return .success(list.map(refreshed))
        }
        if let one = try? ProjectFile.decoder.decode(CheckinProject.self, from: data) {
            return .success([refreshed(one)])
        }
        return .failure(TransferError.invalidJSON)
    }

    /// 导入时重新生成 ID、清空历史，避免和现有项目 / 运行记录冲突
    private static func refreshed(_ project: CheckinProject) -> CheckinProject {
        var p = project
        p.id = UUID()
        p.createdAt = Date()
        p.lastRun = nil
        p.history = []
        p.credential.expiredFlag = false
        return p
    }
}
