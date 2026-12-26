import SwiftUI

struct ProjectDetailView: View {
    @EnvironmentObject private var store: AppStore
    let projectID: UUID
    let autoRunOnAppear: Bool

    @State private var showWebCapture = false
    @State private var showWebConfig = false
    @State private var showEmojiPicker = false
    @State private var showAddStep = false
    @State private var showImportStep = false
    @State private var showUpdateCred = false
    @State private var showShare = false
    @State private var didAutoRun = false
    @State private var editingStep: StepEditTarget? = nil
    @State private var selectedSummary: RunSummary? = nil

    init(projectID: UUID, autoRunOnAppear: Bool = false) {
        self.projectID = projectID
        self.autoRunOnAppear = autoRunOnAppear
    }

    private var project: CheckinProject? { store.project(id: projectID) }

    var body: some View {
        Group {
            if let p = project {
                content(p)
            } else {
                Text("项目不存在或已删除")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func binding(_ fallback: CheckinProject) -> Binding<CheckinProject> {
        Binding(
            get: { store.project(id: projectID) ?? fallback },
            set: { store.update($0) }
        )
    }

    @ViewBuilder
    private func content(_ p: CheckinProject) -> some View {
        let b = binding(p)
        let isRunning = store.runningIDs.contains(projectID)
        ZStack {
            Theme.page.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 14) {
                    headerCard(p, b: b)
                    runStatusCard(p)
                    credentialCard(p, b: b)
                    scheduleCard(p, b: b)
                    engineCard(p, b: b)
                    variablesCard(p, b: b)
                    if p.engine == .pipeline {
                        stepsCard(p, b: b)
                    } else {
                        scriptCard(b: b)
                    }
                    advancedCard(p)
                    historyCard(p)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
        }
        .overlay(alignment: .bottom) {
            if let toast = store.toast {
                Text(toast)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.black.opacity(0.80))
                    .clipShape(Capsule())
                    .padding(.bottom, 86)
                    .transition(.opacity)
            }
        }
        .navigationTitle(p.name.isEmpty ? "签到项目" : p.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button { showShare = true } label: {
                        Label("导出此项目 JSON", systemImage: "square.and.arrow.up")
                    }
                    Button { store.duplicate(p) } label: {
                        Label("复制项目", systemImage: "doc.on.doc")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            bottomBar(p, isRunning: isRunning)
        }
        .sheet(isPresented: $showWebCapture) {
            WebCaptureView(config: p.webCapture, projectName: p.name) { cookie, names in
                applyCapturedCookie(cookie, names: names)
            }
        }
        .sheet(isPresented: $showWebConfig) {
            WebConfigSheet(binding: b, projectID: projectID)
                .environmentObject(store)
        }
        .sheet(isPresented: $showEmojiPicker) {
            EmojiPickerView { emoji in
                var cur = store.project(id: projectID) ?? p
                cur.emoji = emoji
                store.update(cur)
            }
        }
        .sheet(item: $editingStep) { target in
            StepEditorView(step: target.step, isChild: target.isChild) { updated in
                applyStep(updated, target: target)
            }
        }
        .sheet(item: $selectedSummary) { summary in
            RunDetailView(summary: summary, projectName: store.project(id: projectID)?.name ?? p.name)
        }
        .sheet(isPresented: $showShare) {
            ShareSheetView(text: ProjectTransfer.exportJSON([p]))
        }
        .confirmationDialog("添加步骤", isPresented: $showAddStep, titleVisibility: .visible) {
            Button("粘贴圈X抓包记录 / cURL 导入") { showImportStep = true }
            Button("HTTP 请求") { addStep(kind: .http) }
            Button("循环任务（遍历上一个响应的数组）") { addStep(kind: .forEach) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("选择要添加的步骤类型")
        }
        .sheet(isPresented: $showUpdateCred) {
            ImportCurlView(onUpdateCredential: { variables, credKey, shouldRun in
                updateCredentialFromCapture(variables, credKey: credKey, shouldRun: shouldRun)
            })
        }
        .sheet(isPresented: $showImportStep) {
            ImportCurlView(onImportStep: { step, variables, shouldRun in
                applyImportedStep(step, variables: variables)
                if shouldRun {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
                        runNow()
                    }
                }
            })
        }
        .onAppear {
            guard autoRunOnAppear, !didAutoRun else { return }
            didAutoRun = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) {
                if let p = store.project(id: projectID), p.lastRun == nil, !store.runningIDs.contains(projectID) {
                    runNow()
                }
            }
        }
    }

    // MARK: - 头部

    private func headerCard(_ p: CheckinProject, b: Binding<CheckinProject>) -> some View {
        VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Button {
                    showEmojiPicker = true
                } label: {
                    Text(p.emoji.isEmpty ? "📅" : p.emoji)
                        .font(.system(size: 30))
                        .frame(width: 58, height: 58)
                        .background(Theme.fill)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 6) {
                    TextField("项目名称", text: b.name)
                        .font(.headline)
                        .textFieldStyle(.plain)
                    TextField("备注（可选）", text: b.notes)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textFieldStyle(.plain)
                }
                Toggle("", isOn: b.enabled)
                    .labelsHidden()
                    .tint(Theme.accent)
            }
            Divider()
            HStack(spacing: 8) {
                Image(systemName: "key.fill")
                    .font(.caption)
                    .foregroundStyle(Theme.accent)
                Text("凭证变量：\(p.credential.variableName.isEmpty ? "未设置" : p.credential.variableName)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                credentialBadge(p)
            }
        }
        .cardStyle()
    }

    @ViewBuilder
    private func credentialBadge(_ p: CheckinProject) -> some View {
        switch credentialStatus(of: p) {
        case .ok:
            smallBadge("正常", Theme.success)
        case .none:
            smallBadge("按需获取", .secondary)
        case .missing:
            smallBadge("未配置", Theme.warning)
        case .expiringSoon(let date):
            smallBadge("\(DisplayFormat.short(date)) 过期", Theme.warning)
        case .expired:
            smallBadge("已过期", Theme.danger)
        }
    }

    private func smallBadge(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.12))
            .clipShape(Capsule())
            .lineLimit(1)
    }

    // MARK: - 最近运行

    @ViewBuilder
    private func runStatusCard(_ p: CheckinProject) -> some View {
        if let last = p.lastRun {
            SectionCard(title: "最近运行", icon: "bolt.fill") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: last.status.symbol)
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(last.status.color)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(last.headline.isEmpty ? last.status.title : last.headline)
                                .font(.subheadline.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                            Text("\(DisplayFormat.short(last.date)) · \(DisplayFormat.duration(last.durationMs)) · \(DisplayFormat.triggerTitle(last.trigger))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    Button {
                        selectedSummary = last
                    } label: {
                        Label("查看运行日志", systemImage: "doc.text.magnifyingglass")
                            .font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.accent)
                }
            }
        }
    }

    // MARK: - 凭证

    private func credentialCard(_ p: CheckinProject, b: Binding<CheckinProject>) -> some View {
        SectionCard(title: "凭证与 Cookie", icon: "key.fill") {
            VStack(alignment: .leading, spacing: 12) {
                if let warn = credentialWarningText(of: p) {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill").font(.caption).padding(.top, 1)
                        Text(warn).font(.caption).fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(Theme.warning)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.warning.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                HStack {
                    Text("凭证变量名").font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                    TextField("cookie", text: b.credential.variableName)
                        .multilineTextAlignment(.trailing)
                        .font(.system(.subheadline, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .frame(maxWidth: 150)
                }
                Toggle("运行前必须有凭证（为空 / 过期则拦截并提醒）", isOn: b.credential.required)
                    .font(.subheadline)
                if let captured = p.credential.capturedAt {
                    HStack {
                        Text("最近获取").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text(DisplayFormat.dateTime(captured)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let exp = p.credential.expiresAt {
                    HStack {
                        Text("凭证到期时间").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text(DisplayFormat.dateTime(exp))
                            .font(.caption)
                            .foregroundStyle(p.credential.expiredFlag ? Theme.danger : .secondary)
                    }
                }
                Button {
                    showUpdateCred = true
                } label: {
                    Label("凭证过期了？粘贴新抓包一键更新", systemImage: "arrow.triangle.2.circlepath")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
                .background(Theme.accent.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                if p.webCapture.enabled {
                    Button {
                        showWebCapture = true
                    } label: {
                        Label("打开网页获取 \(p.webCapture.variableName.isEmpty ? "cookie" : p.webCapture.variableName)", systemImage: "safari.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white)
                    .background(Theme.gradient)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                Button {
                    showWebConfig = true
                } label: {
                    Label(p.webCapture.enabled ? "网页取 Cookie 设置（已开启）" : "网页取 Cookie 设置（未开启）", systemImage: "globe")
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
                Text("也可以切到下面的「变量」手动粘贴 Cookie / Token。变量值只要是 JWT，保存后会自动识别到期时间，并在到期前 24 小时通知提醒。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - 定时

    private func scheduleCard(_ p: CheckinProject, b: Binding<CheckinProject>) -> some View {
        SectionCard(title: "每日定时", icon: "clock.fill") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("每天自动运行", isOn: b.schedule.enabled)
                    .font(.subheadline)
                if p.schedule.enabled {
                    DatePicker("运行时间", selection: timeBinding(p), displayedComponents: .hourAndMinute)
                        .font(.subheadline)
                }
                Text("到点会发本地通知；App 在前台、从通知点开或系统允许后台刷新时，会自动补跑当天还没完成的任务。iOS 不保证后台准点执行，这是系统限制。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func timeBinding(_ p: CheckinProject) -> Binding<Date> {
        Binding(
            get: {
                let cur = store.project(id: projectID) ?? p
                var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
                comps.hour = max(0, min(23, cur.schedule.hour))
                comps.minute = max(0, min(59, cur.schedule.minute))
                return Calendar.current.date(from: comps) ?? Date()
            },
            set: { newDate in
                guard var cur = store.project(id: projectID) else { return }
                let comps = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                cur.schedule.hour = comps.hour ?? 8
                cur.schedule.minute = comps.minute ?? 0
                store.update(cur)
            }
        )
    }

    // MARK: - 运行方式

    private func engineCard(_ p: CheckinProject, b: Binding<CheckinProject>) -> some View {
        SectionCard(title: "运行方式", icon: "gearshape.2.fill") {
            VStack(alignment: .leading, spacing: 8) {
                Picker("运行方式", selection: b.engine) {
                    ForEach(EngineType.allCases) { type in
                        Text(type.title).tag(type)
                    }
                }
                .pickerStyle(.segmented)
                Text(p.engine == .pipeline
                     ? "可视化步骤：配置 HTTP 请求、循环任务、变量提取与结果判定，不用写代码。"
                     : "JS 脚本：直接粘贴圈X签到脚本。变量表就是 $prefs，支持 $task.fetch / $notify / $prefs / $done / setTimeout / console.log。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - 变量

    private func variablesCard(_ p: CheckinProject, b: Binding<CheckinProject>) -> some View {
        SectionCard(title: "变量（\(p.variables.count)）", icon: "curlybraces") {
            VStack(spacing: 10) {
                if p.variables.isEmpty {
                    Text("还没有变量。模板需要的 token / cookie / 账号等都在这里填写。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(b.variables) { $variable in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            TextField("变量名", text: $variable.key)
                                .font(.system(size: 13, design: .monospaced))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            if !variable.note.isEmpty {
                                Text(variable.note)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                            Button {
                                b.wrappedValue.variables.removeAll { $0.id == variable.id }
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .padding(4)
                            }
                            .buttonStyle(.plain)
                        }
                        TextField(variable.note.isEmpty ? "值" : "值 · \(variable.note)", text: $variable.value)
                            .font(.system(size: 13))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    .padding(10)
                    .background(Theme.fill)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                Button {
                    b.wrappedValue.variables.append(Variable(key: "", value: "", note: ""))
                } label: {
                    Label("添加变量", systemImage: "plus.circle")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
                Text("在 URL / Header / Body / 脚本中用 {{变量名}} 引用。内置变量：{{date}}、{{datetime}}、{{timestamp}}、{{timestamp_ms}}、{{uuid}}。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - 步骤

    private func stepsCard(_ p: CheckinProject, b: Binding<CheckinProject>) -> some View {
        SectionCard(title: "执行步骤（\(p.steps.count)）", icon: "list.number") {
            VStack(spacing: 10) {
                if p.steps.isEmpty {
                    Text("还没有步骤。最省事的方式：点下面「粘贴 cURL 添加步骤」，把圈X / Stream 里复制的签到请求粘进来，自动生成步骤和变量。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(Array(p.steps.enumerated()), id: \.element.id) { index, step in
                    HStack(spacing: 10) {
                        Text("\(index + 1)")
                            .font(.caption.bold())
                            .frame(width: 24, height: 24)
                            .background(Theme.accent.opacity(0.12))
                            .clipShape(Circle())
                            .foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(stepTitle(step))
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Text(stepSummary(step))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Menu {
                            Button {
                                moveStep(from: index, to: index - 1, b: b)
                            } label: {
                                Label("上移", systemImage: "arrow.up")
                            }
                            .disabled(index == 0)
                            Button {
                                moveStep(from: index, to: index + 1, b: b)
                            } label: {
                                Label("下移", systemImage: "arrow.down")
                            }
                            .disabled(index >= p.steps.count - 1)
                            Button(role: .destructive) {
                                removeStep(id: step.id, b: b)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .foregroundStyle(.secondary)
                                .padding(4)
                        }
                    }
                    .padding(10)
                    .background(Theme.fill)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        editingStep = StepEditTarget(step: step, isChild: false)
                    }
                }
                Button {
                    showAddStep = true
                } label: {
                    Label("添加步骤", systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
                .background(Theme.accent.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))

                Button {
                    showImportStep = true
                } label: {
                    Label("粘贴 cURL 添加步骤（抓包）", systemImage: "wand.and.stars")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
                .background(Theme.accent.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
        }
    }

    private func stepTitle(_ step: ActionStep) -> String {
        step.name.isEmpty ? step.kind.title : step.name
    }

    private func stepSummary(_ step: ActionStep) -> String {
        if step.kind == .forEach {
            let filter = step.filterPath.isEmpty ? "" : "（\(step.filterPath) == \(step.filterValue)）"
            return "遍历 \(step.arrayPath)\(filter) · \(step.children.count) 个子步骤"
        }
        return "\(step.method) \(step.url.isEmpty ? "未填 URL" : step.url)"
    }

    private func moveStep(from: Int, to: Int, b: Binding<CheckinProject>) {
        guard to >= 0, to < b.wrappedValue.steps.count, from != to else { return }
        b.wrappedValue.steps.swapAt(from, to)
    }

    private func removeStep(id: UUID, b: Binding<CheckinProject>) {
        b.wrappedValue.steps.removeAll { $0.id == id }
    }

    private func addStep(kind: StepKind) {
        guard var p = store.project(id: projectID) else { return }
        var step: ActionStep
        if kind == .http {
            step = ActionStep(kind: .http, name: "新步骤", method: "POST")
        } else {
            step = ActionStep(kind: .forEach, name: "循环任务")
            step.children = [ActionStep(kind: .http, name: "子请求", method: "POST")]
        }
        p.steps.append(step)
        store.update(p)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            editingStep = StepEditTarget(step: step, isChild: false)
        }
    }

    private func updateCredentialFromCapture(_ variables: [Variable], credKey: String, shouldRun: Bool) {
        guard var p = store.project(id: projectID) else { return }
        let before = p.variables.first(where: { $0.key == (credKey.isEmpty ? p.credential.variableName : credKey) })?.value
        p.mergeCaptured(variables, credentialKey: credKey)
        store.update(p)
        store.saveNow()
        let changed = variables.contains(where: { v in
            let old = before ?? ""
            return v.key == (credKey.isEmpty ? p.credential.variableName : credKey) && v.value != old && !v.value.isEmpty
        })
        if variables.isEmpty {
            store.showToast("没识别到 Cookie / Token，请复制完整的请求头再试")
        } else if changed || before == nil {
            store.showToast("凭证已更新（\(variables.count) 个变量）")
        } else {
            store.showToast("已保存 \(variables.count) 个变量，凭证值没有变化")
        }
        if shouldRun {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
                runNow()
            }
        }
    }

    private func applyImportedStep(_ step: ActionStep, variables: [Variable]) {
        guard var p = store.project(id: projectID) else { return }
        p.engine = .pipeline
        for v in variables {
            if let idx = p.variables.firstIndex(where: { $0.key == v.key }) {
                p.variables[idx].value = v.value
                if p.variables[idx].note.isEmpty { p.variables[idx].note = v.note }
            } else {
                p.variables.append(v)
            }
        }
        p.steps.append(step)
        if let cred = variables.first(where: { $0.key == "cookie" })
            ?? variables.first(where: { $0.key == "authorization" })
            ?? variables.first {
            p.credential.variableName = cred.key
            p.credential.required = true
            p.credential.capturedAt = Date()
            p.credential.expiredFlag = false
            p.credential.lastReason = ""
            p.credential.expiresAt = JWT.expiration(from: cred.value)
        }
        store.update(p)
        store.saveNow()
        store.showToast(variables.isEmpty ? "已添加步骤" : "已添加步骤，并保存 \(variables.count) 个变量")
    }

    private func applyStep(_ updated: ActionStep, target: StepEditTarget) {
        guard var p = store.project(id: projectID) else { return }
        if let idx = p.steps.firstIndex(where: { $0.id == updated.id }) {
            p.steps[idx] = updated
            store.update(p)
        }
    }

    // MARK: - JS 脚本

    private func scriptCard(b: Binding<CheckinProject>) -> some View {
        SectionCard(title: "JS 脚本", icon: "chevron.left.forwardslash.chevron.right") {
            VStack(alignment: .leading, spacing: 8) {
                TextEditor(text: b.script)
                    .font(.system(size: 12, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .frame(minHeight: 330)
                    .padding(6)
                    .background(Theme.fill)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                Text("支持 $task.fetch（Promise）、$notify(title, subtitle, body)、$prefs.valueForKey / setValueForKey、$done、setTimeout / clearTimeout、console.log。脚本里 $prefs.valueForKey('token') 读到的就是上面变量表里的 token。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - 高级

    private func advancedCard(_ p: CheckinProject) -> some View {
        SectionCard(title: "高级", icon: "wrench.and.screwdriver.fill") {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    showWebConfig = true
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "globe").foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("网页取 Cookie 设置").font(.subheadline)
                            Text(p.webCapture.enabled
                                 ? "已开启 · \(p.webCapture.url.isEmpty ? "未填网址" : p.webCapture.url)"
                                 : "未开启（可设置打开哪个网页自动获取 Cookie）")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                    .padding(10)
                    .background(Theme.fill)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)

                HStack(spacing: 8) {
                    Image(systemName: p.allowInsecureTLS ? "lock.open.fill" : "lock.fill")
                        .font(.caption)
                        .foregroundStyle(p.allowInsecureTLS ? Theme.warning : .secondary)
                    Text(p.allowInsecureTLS ? "允许自签名 / 不受信任的 HTTPS 证书（已开启）" : "只信任系统认可的 HTTPS 证书")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                Text("很多小站或 IP 直连接口使用自签证书，如果运行时报“证书不受信任”，到「网页取 Cookie 设置 → 安全」里打开自签名证书开关即可。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - 历史

    @ViewBuilder
    private func historyCard(_ p: CheckinProject) -> some View {
        if !p.history.isEmpty {
            SectionCard(title: "历史记录", icon: "clock.arrow.circlepath") {
                VStack(spacing: 8) {
                    ForEach(Array(p.history.prefix(12))) { run in
                        Button {
                            selectedSummary = run
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: run.status.symbol)
                                    .foregroundStyle(run.status.color)
                                    .font(.system(size: 14, weight: .semibold))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(run.headline.isEmpty ? run.status.title : run.headline)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text("\(DisplayFormat.short(run.date)) · \(DisplayFormat.triggerTitle(run.trigger))")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                Text(DisplayFormat.duration(run.durationMs))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(9)
                            .background(Theme.fill)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - 底部按钮

    private func bottomBar(_ p: CheckinProject, isRunning: Bool) -> some View {
        HStack(spacing: 10) {
            Button {
                runNow()
            } label: {
                HStack(spacing: 8) {
                    if isRunning {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "play.fill")
                    }
                    Text(isRunning ? "正在运行…" : "立即运行")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .background(Theme.gradient)
            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            .disabled(isRunning)
            .opacity(isRunning ? 0.75 : 1)

            if p.webCapture.enabled {
                Button {
                    showWebCapture = true
                } label: {
                    Image(systemName: "safari.fill")
                        .font(.system(size: 19, weight: .semibold))
                        .frame(width: 50, height: 50)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
                .background(Theme.accent.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .background(.ultraThinMaterial)
    }

    private func runNow() {
        store.saveNow()
        Task {
            await store.run(projectID: projectID, trigger: "manual")
            if let last = store.project(id: projectID)?.lastRun {
                selectedSummary = last
            }
        }
    }

    private func applyCapturedCookie(_ cookie: String, names: [String]) {
        guard var p = store.project(id: projectID) else { return }
        var key = p.webCapture.variableName.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.isEmpty { key = "cookie" }
        if let idx = p.variables.firstIndex(where: { $0.key == key }) {
            p.variables[idx].value = cookie
        } else {
            p.variables.append(Variable(key: key, value: cookie, note: "网页自动获取"))
        }
        p.credential.variableName = key
        p.credential.capturedAt = Date()
        p.credential.expiredFlag = false
        p.credential.lastReason = ""
        p.credential.expiresAt = JWT.expiration(from: cookie)
        store.update(p)
        store.saveNow()
        store.showToast("已保存 \(names.count) 个 Cookie 到变量「\(key)」")
    }
}

// MARK: - 网页取 Cookie 设置

struct WebConfigSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let binding: Binding<CheckinProject>
    let projectID: UUID

    var body: some View {
        let b = binding
        let variableName = b.wrappedValue.webCapture.variableName.isEmpty ? "cookie" : b.wrappedValue.webCapture.variableName
        NavigationStack {
            Form {
                Section {
                    Toggle("启用网页取 Cookie", isOn: b.webCapture.enabled)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("登录网页地址").font(.caption).foregroundStyle(.secondary)
                        TextField("https://example.com/login", text: b.webCapture.url, axis: .vertical)
                            .font(.system(size: 13, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("保存到变量名").font(.caption).foregroundStyle(.secondary)
                        TextField("cookie", text: b.webCapture.variableName)
                            .font(.system(size: 13, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                } header: {
                    Text("网页取 Cookie")
                } footer: {
                    Text("打开这个网页，登录完成后点「获取并保存 Cookie」，App 会把 WKWebView 里的全部 Cookie（包含 HttpOnly）保存到变量「\(variableName)」，后续步骤用 {{\(variableName)}} 引用。")
                }

                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("自动保存：必须出现的 Cookie 名（逗号分隔，留空=手动保存）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("如 session,uid", text: Binding(
                            get: { b.wrappedValue.webCapture.autoCookieNames.joined(separator: ",") },
                            set: { newValue in
                                b.wrappedValue.webCapture.autoCookieNames = newValue.split(separator: ",")
                                    .map { $0.trimmingCharacters(in: .whitespaces) }
                                    .filter { !$0.isEmpty }
                            }
                        ))
                        .font(.system(size: 13, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("域名过滤（可选，留空按网页 host 自动匹配）").font(.caption).foregroundStyle(.secondary)
                        TextField("如 example.com", text: b.webCapture.domainFilter)
                            .font(.system(size: 13, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                } header: {
                    Text("自动保存与过滤")
                } footer: {
                    Text("填了「必须出现的 Cookie 名」后，登录成功且这些 Cookie 都出现时会自动保存并关闭网页；留空则登录后手动点保存。")
                }

                Section {
                    Toggle("允许自签名 / 不受信任的 HTTPS 证书", isOn: b.allowInsecureTLS)
                    Text("仅对当前项目生效。接口是 IP 直连或自签证书时打开；正常 HTTPS 站点无需开启。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("安全")
                }
            }
            .navigationTitle("网页取 Cookie 设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        store.saveNow()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}

// MARK: - 图标选择

struct EmojiPickerView: View {
    @Environment(\.dismiss) private var dismiss
    let onPick: (String) -> Void
    private let emojis = ["🛢️", "✈️", "💰", "🍪", "📅", "✅", "🎯", "🎁", "📱", "🎬", "🎵", "📚", "🏃", "☕️", "🍜", "🛒", "💎", "🌤️", "🐱", "🔥", "⚡️", "🧩", "🎮", "💳"]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6), spacing: 10) {
                    ForEach(emojis, id: \.self) { emoji in
                        Button {
                            onPick(emoji)
                            dismiss()
                        } label: {
                            Text(emoji)
                                .font(.system(size: 30))
                                .frame(width: 48, height: 48)
                                .background(Theme.fill)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .navigationTitle("选择图标")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
