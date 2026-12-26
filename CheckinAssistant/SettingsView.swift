import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var importText = ""
    @State private var message: String? = nil
    @State private var showExport = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("启用定时与后台补跑", isOn: $store.schedulerEnabled)
                    Toggle("运行结果 / 凭证过期时发送通知", isOn: $store.notifyOnResult)
                    Button("请求通知权限") {
                        Task {
                            let ok = await NotificationManager.shared.requestAuthorization()
                            await MainActor.run {
                                message = ok ? "通知权限已开启" : "未获得通知权限，请到系统设置 → 签到小助手 → 通知里开启"
                                store.showToast(message ?? "")
                            }
                        }
                    }
                } header: {
                    Text("定时与通知")
                } footer: {
                    Text("iOS 对后台运行限制很严：到点会先发本地通知；App 在前台、从通知点开或系统给到后台刷新机会时，会自动补跑当天还没运行的项目。想要更稳的准点，可以再用「快捷指令」自动化在固定时间打开 App。")
                }

                Section {
                    Button {
                        showExport = true
                    } label: {
                        Label("导出全部项目（JSON）", systemImage: "square.and.arrow.up")
                    }
                    Text("导出内容包含变量里的 Cookie / Token，请勿发给别人。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("数据备份")
                }

                Section {
                    TextEditor(text: $importText)
                        .font(.system(size: 12, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .frame(minHeight: 140)
                    HStack {
                        Button("从剪贴板粘贴") {
                            if let s = UIPasteboard.general.string {
                                importText = s
                            }
                        }
                        Spacer()
                        Button("导入") {
                            doImport()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    if let message = message {
                        Text(message)
                            .font(.subheadline)
                            .foregroundStyle(Theme.accent)
                    }
                } header: {
                    Text("导入项目")
                } footer: {
                    Text("粘贴整份导出 JSON（多个项目），或单个项目 JSON，点导入即可。导入的项目会生成新的 ID，不影响现有项目。")
                }

                Section("关于") {
                    LabeledContent("版本", value: "1.2.0")
                    Text("签到小助手：剪贴板自动识别抓包请求、圈X 记录整段粘贴导入、可视化步骤 + 圈X JS 脚本双引擎；支持网页取 Cookie、登录接口自动捕获 Cookie、JWT 到期识别、凭证过期提醒、每日定时。全部数据只保存在本机。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(isPresented: $showExport) {
                ShareSheetView(text: ProjectTransfer.exportJSON(store.projects))
            }
        }
    }

    private func doImport() {
        let text = importText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            message = "请先粘贴要导入的 JSON"
            return
        }
        switch ProjectTransfer.decode(text) {
        case .success(let projects):
            for p in projects {
                store.add(p)
            }
            message = "已导入 \(projects.count) 个项目"
            importText = ""
        case .failure(let error):
            message = "导入失败：\(error.localizedDescription)"
        }
    }
}

struct ShareSheetView: UIViewControllerRepresentable {
    let text: String

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [text], applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
