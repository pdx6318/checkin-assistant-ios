import SwiftUI

struct RunDetailView: View {
    @Environment(\.dismiss) private var dismiss
    let summary: RunSummary
    let projectName: String

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.page.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        headerCard
                        if !summary.stepLogs.isEmpty {
                            Text("执行明细")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.leading, 4)
                            ForEach(summary.stepLogs) { log in
                                StepLogCard(log: log)
                            }
                        } else if !summary.detail.isEmpty {
                            Text(summary.detail)
                                .font(.footnote)
                                .cardStyle()
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle(projectName.isEmpty ? "运行结果" : "\(projectName) · 运行结果")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: summary.status.symbol)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(summary.status.color)
                VStack(alignment: .leading, spacing: 3) {
                    Text(summary.status.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(summary.status.color)
                    Text(summary.headline.isEmpty ? summary.status.title : summary.headline)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 12) {
                Label(DisplayFormat.short(summary.date), systemImage: "calendar")
                Label(DisplayFormat.duration(summary.durationMs), systemImage: "timer")
                Label(DisplayFormat.triggerTitle(summary.trigger), systemImage: "arrow.clockwise")
                Spacer(minLength: 0)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            if summary.status == .expired || summary.status == .missingCredential {
                Text("凭证处理：打开项目 → 用「打开网页获取 Cookie」重新登录，或到「变量」里更新 Token / Cookie。")
                    .font(.caption)
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct StepLogCard: View {
    let log: StepLog
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: log.outcome.symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(log.outcome.color)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(log.name.isEmpty ? "步骤" : log.name)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        if let status = log.httpStatus, status > 0 {
                            Text("HTTP \(status)")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Theme.fill)
                                .clipShape(Capsule())
                        }
                        Spacer(minLength: 0)
                        if log.durationMs > 0 {
                            Text(DisplayFormat.duration(log.durationMs))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(log.message)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !log.detail.isEmpty {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() }
                } label: {
                    Label(expanded ? "收起原始响应" : "查看原始响应", systemImage: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
                if expanded {
                    ScrollView(.horizontal, showsIndicators: true) {
                        Text(log.detail)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(9)
                    .background(Theme.fill)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .frame(maxHeight: 260)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.leading, CGFloat(log.depth) * 10)
    }
}
