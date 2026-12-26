import SwiftUI

struct TemplatePickerView: View {
    @Environment(\.dismiss) private var dismiss
    let onSelect: (CheckinProject) -> Void
    var onOpenImport: (() -> Void)? = nil

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.page.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 12) {
                        if let onOpenImport = onOpenImport {
                            Button {
                                onOpenImport()
                            } label: {
                                HStack(alignment: .center, spacing: 12) {
                                    Text("🪄")
                                        .font(.system(size: 27))
                                        .frame(width: 48, height: 48)
                                        .background(Theme.accent.opacity(0.14))
                                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("粘贴 cURL 一键导入（推荐）")
                                            .font(.headline)
                                            .foregroundStyle(.primary)
                                        Text("微信小程序 / App 里的签到接口在浏览器打不开？用圈X 复制那条请求的 cURL，粘贴进来自动识别网址、请求头、请求体和 Token。")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .multilineTextAlignment(.leading)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    Spacer(minLength: 4)
                                    Image(systemName: "arrow.right.circle.fill")
                                        .font(.system(size: 22))
                                        .foregroundStyle(Theme.accent)
                                }
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Theme.accent.opacity(0.08))
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .stroke(Theme.accent.opacity(0.35), lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                        ForEach(ProjectTemplates.all) { tpl in
                            Button {
                                onSelect(tpl.make())
                            } label: {
                                HStack(alignment: .top, spacing: 12) {
                                    Text(tpl.emoji)
                                        .font(.system(size: 27))
                                        .frame(width: 48, height: 48)
                                        .background(Theme.accent.opacity(0.10))
                                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(tpl.name)
                                            .font(.headline)
                                            .foregroundStyle(.primary)
                                            .multilineTextAlignment(.leading)
                                        Text(tpl.subtitle)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .multilineTextAlignment(.leading)
                                            .fixedSize(horizontal: false, vertical: true)
                                        if !tpl.requirement.isEmpty {
                                            Text(tpl.requirement)
                                                .font(.caption2)
                                                .foregroundStyle(Theme.accent)
                                                .multilineTextAlignment(.leading)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                    Spacer(minLength: 4)
                                    Image(systemName: "plus.circle.fill")
                                        .font(.system(size: 22))
                                        .foregroundStyle(Theme.accent)
                                }
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Theme.card)
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                        Text("模板创建后都会成为独立的普通项目，可自由修改步骤、变量、判定规则和定时。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.top, 4)
                    }
                    .padding(16)
                }
            }
            .navigationTitle("从模板添加")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
