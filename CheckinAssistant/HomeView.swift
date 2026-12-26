import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var path: [UUID] = []
    @State private var showTemplates = false
    @State private var showImport = false
    @State private var importPrefill: String = ""
    @State private var showSettings = false
    @State private var autoRunID: UUID? = nil
    @State private var pendingDelete: CheckinProject? = nil

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                Theme.page.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 14) {
                        if let cand = store.clipboardCandidate {
                            ClipboardBanner(
                                candidate: cand,
                                onPrimary: { handleClipboardPrimary() },
                                onNewProject: { generateFromClipboard(cand) },
                                onEdit: { editFromClipboard(cand) },
                                onDismiss: { store.dismissClipboardCandidate() }
                            )
                        }
                        SummaryCard(stats: store.todayStats(), dateText: DisplayFormat.today(Date()) + " · " + relativeNow())
                        if store.projects.isEmpty {
                            EmptyStateCard(onImport: { showImport = true }, onTemplates: { showTemplates = true }, onBlank: createBlank)
                        } else {
                            ForEach(store.projects) { project in
                                ProjectCard(project: project, isRunning: store.runningIDs.contains(project.id))
                                    .onTapGesture { path.append(project.id) }
                                    .contextMenu {
                                        Button {
                                            Task { await store.run(projectID: project.id) }
                                        } label: {
                                            Label("立即运行", systemImage: "play.fill")
                                        }
                                        Button {
                                            store.duplicate(project)
                                        } label: {
                                            Label("复制项目", systemImage: "doc.on.doc")
                                        }
                                        Button(role: .destructive) {
                                            pendingDelete = project
                                        } label: {
                                            Label("删除", systemImage: "trash")
                                        }
                                    }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 30)
                }
                .refreshable {
                    await store.handleForeground()
                }
            }
            .navigationTitle("签到小助手")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if !store.projects.isEmpty {
                        Button {
                            Task { await store.runAll() }
                        } label: {
                            Label("全部运行", systemImage: "play.circle")
                        }
                        .disabled(!store.runningIDs.isEmpty)
                    }
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape")
                    }
                    Menu {
                        Button { showImport = true } label: {
                            Label("粘贴抓包 / cURL 一键导入（推荐）", systemImage: "wand.and.stars")
                        }
                        Button { showTemplates = true } label: {
                            Label("从模板添加", systemImage: "square.grid.2x2")
                        }
                        Button { createBlank() } label: {
                            Label("新建空白项目", systemImage: "plus.square")
                        }
                        Button { showSettings = true } label: {
                            Label("导入 / 导出 / 设置", systemImage: "ellipsis.circle")
                        }
                    } label: {
                        Image(systemName: "plus.circle.fill").font(.system(size: 21))
                    }
                }
            }
            .navigationDestination(for: UUID.self) { id in
                ProjectDetailView(projectID: id, autoRunOnAppear: autoRunID == id)
            }
            .sheet(isPresented: $showTemplates) {
                TemplatePickerView(onSelect: { project in
                    store.add(project)
                    showTemplates = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        path.append(project.id)
                    }
                }, onOpenImport: {
                    showTemplates = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        showImport = true
                    }
                })
            }
            .sheet(isPresented: $showImport, onDismiss: { importPrefill = "" }) {
                ImportCurlView(initialText: importPrefill, onImportProject: { project, shouldRun in
                    handleImportedProject(project, shouldRun: shouldRun)
                })
            }
            .sheet(isPresented: $showSettings) {
                SettingsView().environmentObject(store)
            }
            .alert("删除项目？", isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            )) {
                Button("删除", role: .destructive) {
                    if let p = pendingDelete {
                        store.delete(ids: [p.id])
                    }
                    pendingDelete = nil
                }
                Button("取消", role: .cancel) {
                    pendingDelete = nil
                }
            } message: {
                Text("将同时删除「\(pendingDelete?.name ?? "")」的运行记录和定时提醒，无法恢复。")
            }
            .onAppear {
                store.handleLaunch()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                    store.checkClipboardIfNeeded()
                }
            }
            .onChange(of: scenePhase) { phase in
                if phase == .active {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                        store.checkClipboardIfNeeded()
                    }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .checkinOpenProject)) { note in
                guard let str = note.object as? String, let id = UUID(uuidString: str), store.project(id: id) != nil else { return }
                if path.last != id {
                    path.append(id)
                }
            }
        }
    }

    private func createBlank() {
        let project = ProjectTemplates.blank.make()
        store.add(project)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            path.append(project.id)
        }
    }

    // MARK: - 剪贴板发现请求

    private func handleClipboardPrimary() {
        guard let c = store.clipboardCandidate else { return }
        if c.matchedProjectID != nil {
            updateFromClipboard(c)
        } else {
            generateFromClipboard(c)
        }
    }

    private func updateFromClipboard(_ c: ClipboardCandidate) {
        guard let pid = c.matchedProjectID else { return }
        store.dismissClipboardCandidate()
        store.mergeCaptured(c.variables, credentialKey: c.credentialVariable, into: pid)
        if path.last != pid { path.append(pid) }
        Task { await store.run(projectID: pid) }
    }

    private func generateFromClipboard(_ c: ClipboardCandidate) {
        store.dismissClipboardCandidate()
        var p = c.result.project
        if p.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            p.name = "抓包导入项目"
        }
        handleImportedProject(p, shouldRun: true)
    }

    private func editFromClipboard(_ c: ClipboardCandidate) {
        store.dismissClipboardCandidate()
        importPrefill = c.text
        showImport = true
    }

    private func handleImportedProject(_ project: CheckinProject, shouldRun: Bool) {
        var p = project
        if p.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            p.name = "抓包导入项目"
        }
        store.add(p)
        store.saveNow()
        autoRunID = shouldRun ? p.id : nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            path.append(p.id)
        }
    }

    private func relativeNow() -> String {
        let hour = Calendar.current.component(.hour, from: Date())
        if hour < 5 { return "夜深了" }
        if hour < 9 { return "早上好" }
        if hour < 12 { return "上午好" }
        if hour < 14 { return "中午好" }
        if hour < 18 { return "下午好" }
        return "晚上好"
    }
}

// MARK: - 顶部概览卡片

struct SummaryCard: View {
    let stats: TodayStats
    let dateText: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(dateText)
                        .font(.subheadline)
                        .foregroundStyle(Color.white.opacity(0.85))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(stats.headline)
                        .font(.title3.bold())
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.22), lineWidth: 6)
                    Circle()
                        .trim(from: 0, to: CGFloat(stats.progress > 0 ? stats.progress : 0.0001))
                        .stroke(Color.white, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text(stats.progressText)
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                }
                .frame(width: 58, height: 58)
            }
            HStack(spacing: 6) {
                statChip("成功", stats.success, "checkmark.circle.fill")
                statChip("已完成", stats.already, "checkmark.seal.fill")
                statChip("失败", stats.failed + stats.partial, "xmark.circle.fill")
                if stats.pending > 0 {
                    statChip("待运行", stats.pending, "clock.fill")
                }
                Spacer(minLength: 0)
            }
            if stats.issues > 0 {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.caption)
                    Text("有 \(stats.issues) 个项目的凭证已过期或未配置，点开项目重新获取")
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.16))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .padding(18)
        .background(Theme.gradient)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: Theme.accent.opacity(0.22), radius: 14, x: 0, y: 7)
    }

    private func statChip(_ title: String, _ count: Int, _ symbol: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
            Text("\(title) \(count)").font(.system(size: 11, weight: .semibold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.16))
        .clipShape(Capsule())
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

// MARK: - 项目卡片

struct ProjectCard: View {
    @EnvironmentObject private var store: AppStore
    let project: CheckinProject
    let isRunning: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(project.emoji.isEmpty ? "📅" : project.emoji)
                .font(.system(size: 26))
                .frame(width: 46, height: 46)
                .background(Theme.fill)
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(project.name)
                        .font(.headline)
                        .lineLimit(1)
                    statusPill
                    if !project.enabled {
                        Text("已停用")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 8) {
                    Label(scheduleText, systemImage: "clock")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let last = project.lastRun {
                        Text("· \(DisplayFormat.relative(last.date))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if project.engine == .script {
                        Text("JS")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Theme.accent.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                }
                if let warn = credentialWarningText(of: project) {
                    Label(warn, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.warning)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let last = project.lastRun {
                    Text(last.headline.isEmpty ? last.status.title : last.headline)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(project.notes.isEmpty ? project.engine.subtitle : project.notes)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 2)

            Button {
                Task { await store.run(projectID: project.id) }
            } label: {
                ZStack {
                    if isRunning {
                        ProgressView().tint(Theme.accent)
                    } else {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 30))
                            .foregroundStyle(Theme.accent)
                    }
                }
                .frame(width: 38, height: 38)
            }
            .buttonStyle(.plain)
            .disabled(isRunning)
            .accessibilityLabel("运行 \(project.name)")
        }
        .cardStyle()
    }

    private var scheduleText: String {
        if project.schedule.enabled {
            return String(format: "每天 %02d:%02d", project.schedule.hour, project.schedule.minute)
        }
        return "未设定时"
    }

    @ViewBuilder private var statusPill: some View {
        let info = statusInfo
        Text(info.0)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(info.1)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(info.1.opacity(0.12))
            .clipShape(Capsule())
            .lineLimit(1)
    }

    private var statusInfo: (String, Color) {
        if isRunning { return ("运行中", Theme.accent) }
        switch credentialStatus(of: project) {
        case .expired:
            return ("凭证过期", Theme.danger)
        case .missing:
            return ("待配置", Theme.warning)
        default:
            break
        }
        guard let last = project.lastRun else { return ("未运行", .secondary) }
        return (last.status.title, last.status.color)
    }
}

// MARK: - 空状态

struct EmptyStateCard: View {
    let onImport: () -> Void
    let onTemplates: () -> Void
    let onBlank: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(Theme.accent.opacity(0.12)).frame(width: 88, height: 88)
                Image(systemName: "checklist")
                    .font(.system(size: 36, weight: .semibold))
                    .foregroundStyle(Theme.accent)
            }
            Text("还没有签到项目")
                .font(.title3.bold())
            Text("微信小程序里的签到抓不到网址？在圈X 里点开那条抓包记录，把里面的内容复制出来，回到这里就会自动弹出提示，一键生成项目。也可以从模板创建，或直接粘贴圈X脚本。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button(action: onImport) {
                Label("粘贴抓包一键导入", systemImage: "wand.and.stars")
                    .font(.headline)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                    .background(Theme.accent)
                    .foregroundStyle(.white)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            HStack(spacing: 18) {
                Button("从模板添加", action: onTemplates)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.accent)
                Button("新建空白项目", action: onBlank)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity)
        .cardStyle()
    }
}

// MARK: - 剪贴板发现请求提示条

struct ClipboardBanner: View {
    let candidate: ClipboardCandidate
    let onPrimary: () -> Void
    let onNewProject: () -> Void
    let onEdit: () -> Void
    let onDismiss: () -> Void

    private var matched: Bool { candidate.matchedProjectID != nil }

    private var titleText: String {
        if matched {
            return "剪贴板里有新请求，可更新「\(candidate.matchedProjectName ?? candidate.projectName)」的凭证"
        }
        return "剪贴板里发现签到请求"
    }

    private var varsText: String {
        if candidate.variables.isEmpty {
            return "未识别到 Cookie / Token 字段，将按普通请求生成"
        }
        let keys = candidate.variables.prefix(3).map { "{{\($0.key)}}" }.joined(separator: " ")
        return "识别到 \(candidate.variables.count) 个变量：\(keys)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "clipboard.fill")
                    .font(.subheadline)
                    .foregroundStyle(Theme.accent)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 4) {
                    Text(titleText)
                        .font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        Text(candidate.method)
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Theme.accent)
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        Text(candidate.displayURL)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Text(varsText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                        .padding(5)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("忽略")
            }
            HStack(spacing: 8) {
                if matched {
                    bannerButton("更新凭证并运行", filled: true, action: onPrimary)
                    bannerButton("新建项目", filled: false, action: onNewProject)
                } else {
                    bannerButton("一键生成并运行", filled: true, action: onPrimary)
                }
                bannerButton("查看/编辑", filled: false, action: onEdit)
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.accent.opacity(0.08))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Theme.accent.opacity(0.28), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func bannerButton(_ title: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(filled ? Color.white : Theme.accent)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(filled ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Theme.accent.opacity(0.12)))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
