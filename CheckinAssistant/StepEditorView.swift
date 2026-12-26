import SwiftUI

struct StepEditTarget: Identifiable {
    let id = UUID()
    var step: ActionStep
    var isChild: Bool
}

struct StepEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var step: ActionStep
    @State private var childTarget: StepEditTarget? = nil
    let isChild: Bool
    let onSave: (ActionStep) -> Void

    init(step: ActionStep, isChild: Bool, onSave: @escaping (ActionStep) -> Void) {
        _step = State(initialValue: step)
        self.isChild = isChild
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                basicsSection
                if step.kind == .http {
                    httpSections
                } else {
                    forEachSections
                }
                extractorsSection
                rulesSection
                advancedSection
            }
            .navigationTitle(step.kind == .http ? "HTTP 步骤" : "循环任务")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        onSave(step)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .sheet(item: $childTarget) { target in
                StepEditorView(step: target.step, isChild: true) { updated in
                    if let idx = step.children.firstIndex(where: { $0.id == updated.id }) {
                        step.children[idx] = updated
                    }
                }
            }
        }
    }

    // MARK: - 基本信息

    @ViewBuilder
    private var basicsSection: some View {
        Section("基本信息") {
            TextField("步骤名称", text: $step.name)
            if !isChild {
                Picker("步骤类型", selection: $step.kind) {
                    ForEach(StepKind.allCases) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .onChange(of: step.kind) { newKind in
                    if newKind == .forEach && step.name == "新步骤" {
                        step.name = "循环任务"
                    }
                }
            }
        }
    }

    // MARK: - HTTP 请求

    @ViewBuilder
    private var httpSections: some View {
        Section("请求") {
            Picker("请求方法", selection: $step.method) {
                ForEach(["GET", "POST", "PUT", "DELETE", "PATCH"], id: \.self) { m in
                    Text(m).tag(m)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("URL（支持 {{变量}}）").font(.caption).foregroundStyle(.secondary)
                TextField("https://...", text: $step.url, axis: .vertical)
                    .font(.system(size: 13, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
            }
        }

        Section("Headers（\(step.headers.count)）") {
            ForEach($step.headers) { $header in
                HStack(spacing: 6) {
                    TextField("名称", text: $header.key)
                        .font(.system(size: 13, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .frame(width: 108)
                    Divider().frame(height: 22)
                    TextField("值", text: $header.value)
                        .font(.system(size: 13, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        step.headers.removeAll { $0.id == header.id }
                    } label: {
                        Image(systemName: "minus.circle.fill").foregroundStyle(Theme.danger)
                    }
                    .buttonStyle(.plain)
                }
            }
            Button {
                step.headers.append(KeyValue())
            } label: {
                Label("添加 Header", systemImage: "plus.circle")
            }
            Text("值支持模板：{{token}}、{{cookie}}、{{urlencode:email}}；不要手填 Host / Content-Length / Accept-Encoding。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        Section("Body") {
            TextEditor(text: $step.body)
                .font(.system(size: 13, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .frame(minHeight: 110)
            Text("支持 {{变量}}、{{item.xxx}}、{{json:变量}}、{{urlencode:变量}}、{{base64:变量}}、{{md5:变量}} 以及 {{变量|默认值}}。GET 请求会忽略 Body。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 循环任务

    @ViewBuilder
    private var forEachSections: some View {
        Section("循环来源（上一个响应的 JSON）") {
            LabeledField(title: "数组路径", placeholder: "data", text: $step.arrayPath, monospaced: true)
            LabeledField(title: "筛选字段（留空=不过滤）", placeholder: "如 finishedStatus", text: $step.filterPath, monospaced: true)
            LabeledField(title: "筛选值", placeholder: "如 2", text: $step.filterValue, monospaced: true)
            LabeledField(title: "循环变量名", placeholder: "item", text: $step.itemKey, monospaced: true)
            Stepper("最多执行 \(step.maxCount) 项", value: $step.maxCount, in: 1...200)
            Text("例：上一个接口返回 {\"data\":[{\"taskName\":\"签到\",\"finishedStatus\":2}]}，数组路径填 data、筛选字段 finishedStatus、筛选值 2；循环体里用 {{item.taskName}} 取值、{{item}} 取整项 JSON。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        Section("循环体（\(step.children.count) 个子步骤）") {
            ForEach(Array(step.children.enumerated()), id: \.element.id) { index, child in
                Button {
                    childTarget = StepEditTarget(step: child, isChild: true)
                } label: {
                    HStack(spacing: 8) {
                        Text("\(index + 1)")
                            .font(.caption.bold())
                            .frame(width: 22, height: 22)
                            .background(Theme.accent.opacity(0.12))
                            .clipShape(Circle())
                            .foregroundStyle(Theme.accent)
                        Text(child.name.isEmpty ? "子步骤" : child.name)
                            .foregroundStyle(.primary)
                        Spacer()
                        Text(child.method)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(.plain)
            }
            .onDelete { offsets in
                step.children.remove(atOffsets: offsets)
            }
            Button {
                let child = ActionStep(kind: .http, name: "子请求", method: "POST")
                step.children.append(child)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    childTarget = StepEditTarget(step: child, isChild: true)
                }
            } label: {
                Label("添加子步骤（HTTP 请求）", systemImage: "plus.circle")
            }
            Text("子步骤会按顺序对每一项执行一次；某一项失败不会影响其他项，凭证失效会立即中止整个任务。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 变量提取

    @ViewBuilder
    private var extractorsSection: some View {
        Section {
            ForEach($step.extractors) { $ex in
                HStack(spacing: 6) {
                    TextField("变量名", text: $ex.name)
                        .font(.system(size: 13, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .frame(width: 88)
                    Divider().frame(height: 22)
                    TextField("data.token / regex:... / header:...", text: $ex.path)
                        .font(.system(size: 13, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        step.extractors.removeAll { $0.id == ex.id }
                    } label: {
                        Image(systemName: "minus.circle.fill").foregroundStyle(Theme.danger)
                    }
                    .buttonStyle(.plain)
                }
            }
            Button {
                step.extractors.append(Extractor())
            } label: {
                Label("添加变量提取", systemImage: "plus.circle")
            }
            Text("从响应中提取变量给后面的步骤用：JSON 路径（data.token）、正则（regex:token=([^;]+)，取第一组）、响应头（header:set-cookie）。")
                .font(.caption)
                .foregroundStyle(.secondary)
        } header: {
            Text("变量提取（可选）")
        }
    }

    // MARK: - 结果判定

    @ViewBuilder
    private var rulesSection: some View {
        conditionSection("成功条件", "全部满足才算成功。不填时：HTTP 2xx 视为成功；填了成功条件但没满足，则判为失败（或“已完成”）。", \.rules.success)
        conditionSection("已完成条件", "全部满足则记为「今日已完成」，不算失败。", \.rules.alreadyDone)
        conditionSection("凭证失效条件", "全部满足则判定 Cookie / Token 过期，项目会标记为“凭证过期”并提醒你重新获取。HTTP 401 也会自动视为过期。", \.rules.expired)

        Section("结果文案（可选）") {
            Toggle("该步骤的结果作为项目主标题候选", isOn: $step.rules.headline)
            Text("像“登录获取 Cookie”这类准备步骤可以关掉，让最终签到步骤的文案显示在首页卡片上。")
                .font(.caption)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 4) {
                Text("提示字段路径（逗号分隔）").font(.caption).foregroundStyle(.secondary)
                TextField("message,msg", text: Binding(
                    get: { step.rules.messagePaths.joined(separator: ",") },
                    set: { newValue in
                        step.rules.messagePaths = newValue.split(separator: ",")
                            .map { $0.trimmingCharacters(in: .whitespaces) }
                            .filter { !$0.isEmpty }
                    }
                ))
                .font(.system(size: 13, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("成功文案模板").font(.caption).foregroundStyle(.secondary)
                TextField("如：签到成功，获得 {{res.data.points}} 积分", text: $step.rules.successTemplate, axis: .vertical)
                    .font(.system(size: 13))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("已完成文案模板").font(.caption).foregroundStyle(.secondary)
                TextField("如：今日已签到", text: $step.rules.alreadyTemplate, axis: .vertical)
                    .font(.system(size: 13))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("失败文案模板").font(.caption).foregroundStyle(.secondary)
                TextField("可选", text: $step.rules.failureTemplate, axis: .vertical)
                    .font(.system(size: 13))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            Text("模板里 {{res.字段}} 取本次响应的 JSON 字段（如 {{res.data.pointsValue}}），{{item.xxx}} 取循环项。文案留空时会从上面的提示字段读取 message / msg。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func conditionSection(_ title: String, _ hint: String, _ keyPath: WritableKeyPath<ActionStep, [Condition]>) -> some View {
        let binding = Binding<[Condition]>(
            get: { step[keyPath: keyPath] },
            set: { step[keyPath: keyPath] = $0 }
        )
        Section {
            ForEach(binding) { $cond in
                ConditionRow(cond: $cond) {
                    step[keyPath: keyPath].removeAll { $0.id == cond.id }
                }
            }
            Button {
                step[keyPath: keyPath].append(Condition())
            } label: {
                Label("添加条件", systemImage: "plus.circle")
            }
            Text(hint)
                .font(.caption)
                .foregroundStyle(.secondary)
        } header: {
            Text(title)
        }
    }

    // MARK: - 高级

    @ViewBuilder
    private var advancedSection: some View {
        Section("高级") {
            if step.kind == .http {
                Toggle("捕获响应中的 Set-Cookie 到变量", isOn: $step.captureCookies)
                if step.captureCookies {
                    TextField("保存到变量名", text: $step.cookieVariable)
                        .font(.system(size: 13, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Text("登录接口返回的 Set-Cookie 会拼成 name=value; name2=value2 存入该变量，后续步骤可用 {{" + step.cookieVariable + "}} 引用。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Stepper(step.kind == .forEach ? "每轮之间等待 \(step.delayAfterMs) ms" : "执行后等待 \(step.delayAfterMs) ms",
                    value: $step.delayAfterMs, in: 0...10000, step: 100)
            if step.kind == .http {
                Toggle("失败后继续执行后续步骤", isOn: $step.continueOnFailure)
            }
            Text("路径示例：code / data.list[0].name / $status（HTTP 状态码）/ $raw（原始响应文本）/ header.set-cookie（响应头）。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

struct ConditionRow: View {
    @Binding var cond: Condition
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                TextField("字段路径", text: $cond.path)
                    .font(.system(size: 13, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Picker("操作", selection: $cond.op) {
                    ForEach(CompareOp.allCases) { op in
                        Text(op.title).tag(op)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 84)
                Button(action: onDelete) {
                    Image(systemName: "minus.circle.fill").foregroundStyle(Theme.danger)
                }
                .buttonStyle(.plain)
            }
            if cond.op.needsValue {
                TextField("比较值", text: $cond.value)
                    .font(.system(size: 13, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
        }
    }
}

struct LabeledField: View {
    let title: String
    let placeholder: String
    @Binding var text: String
    var monospaced: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            TextField(placeholder, text: $text)
                .font(monospaced ? .system(size: 13, design: .monospaced) : .subheadline)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
    }
}
