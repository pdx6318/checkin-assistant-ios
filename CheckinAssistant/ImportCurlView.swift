import SwiftUI
import UIKit

/// 粘贴 cURL / 原始 HTTP 请求 → 自动识别 → 一键生成项目或追加步骤
struct ImportCurlView: View {
    @Environment(\.dismiss) private var dismiss
    var onImportProject: ((CheckinProject, Bool) -> Void)? = nil
    var onImportStep: ((ActionStep, [Variable], Bool) -> Void)? = nil

    @State private var text = ""
    @State private var name = ""
    @State private var autoRun = true
    @State private var errorText: String? = nil
    @State private var showGuide = true

    private var isStepMode: Bool { onImportStep != nil }
    private var analysis: CurlImportResult? { CurlImporter.analyze(text) }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.page.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 14) {
                        guideCard
                        inputCard
                        if let result = analysis {
                            previewCard(result)
                            nameCard(result)
                        } else if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            notRecognizedCard
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 24)
                }
            }
            .navigationTitle(isStepMode ? "粘贴 cURL 添加步骤" : "粘贴 cURL 一键导入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) { bottomBar }
            .alert("提示", isPresented: Binding(
                get: { errorText != nil },
                set: { if !$0 { errorText = nil } }
            )) {
                Button("好", role: .cancel) { errorText = nil }
            } message: {
                Text(errorText ?? "")
            }
        }
    }

    // MARK: - 抓包说明

    private var guideCard: some View {
        SectionCard(title: "微信小程序 / App 里的签到怎么抓？", icon: "hand.tap.fill") {
            VStack(alignment: .leading, spacing: 10) {
                if showGuide {
                    guideRow(1, "打开圈X（或 Stream / Thor），开启抓包和 HTTPS 解密。圈X 第一次用要先安装并信任它的证书（设置 → 通用 → 关于本机 → 证书信任设置）。")
                    guideRow(2, "打开微信小程序，正常点一次「签到」；回到抓包记录，找到刚产生的那条请求（通常是 checkin / sign / task / user 之类的地址）。")
                    guideRow(3, "长按那条请求 → 复制 cURL（Stream / Thor 里是「导出为 cURL」或「复制为 cURL」）。")
                    guideRow(4, "回到这里粘贴，点底部按钮即可。网址、请求头、请求体、Token / Cookie 都会自动识别成项目，并立即试跑一次。")
                    Text("抓包只在你自己的手机上进行，粘贴的内容只保存在本机，不会上传。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { showGuide.toggle() }
                } label: {
                    HStack(spacing: 4) {
                        Text(showGuide ? "收起说明" : "查看抓包步骤")
                        Image(systemName: showGuide ? "chevron.up" : "chevron.down")
                    }
                    .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.accent)
            }
        }
    }

    private func guideRow(_ index: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("\(index)")
                .font(.caption2.bold())
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(Theme.accent)
                .clipShape(Circle())
            Text(text)
                .font(.caption)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - 输入

    private var inputCard: some View {
        SectionCard(title: "粘贴请求", icon: "doc.on.clipboard") {
            VStack(alignment: .leading, spacing: 10) {
                ZStack(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("在这里粘贴 cURL，例如：\ncurl 'https://xxx.com/api/checkin' \\\n  -H 'token: ...' \\\n  --data-raw '{}'")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .padding(.top, 8)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $text)
                        .font(.system(size: 12, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 170)
                }
                .padding(6)
                .background(Theme.fill)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                HStack(spacing: 10) {
                    Button {
                        if let s = UIPasteboard.general.string, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            text = s
                        } else {
                            errorText = "剪贴板里没有文本。请先在圈X / Stream / Thor 里对签到请求点「复制 cURL」。"
                        }
                    } label: {
                        Label("从剪贴板粘贴", systemImage: "doc.on.clipboard")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.accent)
                    .background(Theme.accent.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    if !text.isEmpty {
                        Button {
                            text = ""
                            name = ""
                        } label: {
                            Label("清空", systemImage: "xmark.circle")
                                .font(.subheadline.weight(.medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .background(Theme.fill)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
                Text("也支持直接粘贴原始 HTTP 请求（POST /api/xxx HTTP/1.1 + 请求头 + 空行 + 请求体），或者只粘贴一条网址。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var notRecognizedCard: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.warning)
                .font(.caption)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text("还没识别出请求")
                    .font(.subheadline.weight(.semibold))
                Text("请确认粘贴的内容以 curl 开头，或者是「GET /api/xxx HTTP/1.1」这样的原始请求。在圈X里长按抓包记录选「复制 cURL」即可。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.warning.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - 识别结果

    private func previewCard(_ result: CurlImportResult) -> some View {
        SectionCard(title: "识别结果", icon: "sparkles") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 8) {
                    Text(result.step.method)
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Theme.accent)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    Text(result.displayURL)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.primary)
                        .lineLimit(3)
                        .truncationMode(.middle)
                }
                HStack(spacing: 6) {
                    chip("请求头 \(result.step.headers.count)")
                    if !result.step.body.isEmpty {
                        chip("请求体 \(result.step.body.count) 字")
                    }
                    chip(result.variables.isEmpty ? "无凭证字段" : "识别 \(result.variables.count) 个变量")
                }
                if result.variables.isEmpty {
                    Text("没有发现 Cookie / Token 之类的字段，已按普通请求生成。如果这个接口需要登录才能签到，说明抓到的可能不是签到请求，或者凭据在别处。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(spacing: 6) {
                        ForEach(result.variables) { v in
                            HStack(spacing: 8) {
                                Text("{{\(v.key)}}")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Theme.accent)
                                    .lineLimit(1)
                                Text(v.note)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Text(mask(v.value))
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(Theme.fill)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
                if !result.credentialVariable.isEmpty {
                    Label("凭证变量：\(result.credentialVariable)。已自动开启凭证检查，过期或失效会提醒；以后重新抓包粘贴一次就会更新。", systemImage: "key.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func chip(_ title: String) -> some View {
        Text(title)
            .font(.caption2.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(Theme.fill)
            .clipShape(Capsule())
            .lineLimit(1)
    }

    private func mask(_ value: String) -> String {
        if value.count <= 6 {
            return String(repeating: "•", count: max(3, value.count))
        }
        return String(value.prefix(3)) + "••••" + String(value.suffix(3))
    }

    // MARK: - 名称

    private func nameCard(_ result: CurlImportResult) -> some View {
        SectionCard(title: isStepMode ? "步骤名称" : "项目名称", icon: "tag.fill") {
            TextField(result.suggestedName, text: $name)
                .font(.subheadline)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(10)
                .background(Theme.fill)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    // MARK: - 底部

    private var bottomBar: some View {
        VStack(spacing: 8) {
            Toggle(isStepMode ? "添加后立即运行一次，查看返回结果" : "生成后立即运行一次，查看返回结果", isOn: $autoRun)
                .font(.subheadline)
                .tint(Theme.accent)
            Button {
                handleGenerate()
            } label: {
                Label(isStepMode ? "添加为步骤" : "生成签到项目", systemImage: "wand.and.stars")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .background(analysis == nil ? AnyShapeStyle(Color.gray.opacity(0.45)) : AnyShapeStyle(Theme.gradient))
            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            .disabled(analysis == nil)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background(.ultraThinMaterial)
    }

    private func handleGenerate() {
        guard let result = analysis else {
            errorText = "没有识别出 HTTP 请求。请确认粘贴的内容以 curl 开头，或者是「POST /api/xxx HTTP/1.1」这样的原始请求。"
            return
        }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let cb = onImportProject {
            var project = result.project
            if !trimmedName.isEmpty { project.name = trimmedName }
            cb(project, autoRun)
        } else if let cb = onImportStep {
            var step = result.step
            if !trimmedName.isEmpty { step.name = trimmedName }
            cb(step, result.variables, autoRun)
        }
        dismiss()
    }
}
