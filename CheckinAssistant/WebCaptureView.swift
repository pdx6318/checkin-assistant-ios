import SwiftUI
import WebKit

final class WebViewHolder: ObservableObject {
    weak var webView: WKWebView?
}

enum WebViewEvent {
    case started(String)
    case finished(String)
    case failed(String)
}

/// 打开项目配置的登录网页，用户登录后抓取 WKWebView 里的全部 Cookie（含 HttpOnly）并保存到项目变量
struct WebCaptureView: View {
    @Environment(\.dismiss) private var dismiss
    let config: WebCaptureConfig
    let projectName: String
    let onSaved: (String, [String]) -> Void

    @StateObject private var holder = WebViewHolder()
    @State private var reloadToken = 0
    @State private var banner: String? = nil
    @State private var bannerIsError = false
    @State private var didAutoSave = false
    @State private var isCapturing = false

    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                if normalizedURLString.isEmpty {
                    missingURLView
                } else {
                    WebView(urlString: normalizedURLString, reloadToken: reloadToken, holder: holder) { event in
                        handle(event)
                    }
                    .ignoresSafeArea(edges: .bottom)
                }
                if let banner = banner {
                    HStack(spacing: 6) {
                        Image(systemName: bannerIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        Text(banner).lineLimit(2)
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(bannerIsError ? Theme.warning : Theme.success)
                    .clipShape(Capsule())
                    .padding(.top, 10)
                    .padding(.horizontal, 16)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .navigationTitle(projectName.isEmpty ? "获取 Cookie" : "\(projectName) · 获取 Cookie")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        reloadToken += 1
                        banner = nil
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(normalizedURLString.isEmpty)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !normalizedURLString.isEmpty {
                    VStack(spacing: 8) {
                        if config.autoCookieNames.isEmpty {
                            Text("第 1 步：在网页里完成登录。第 2 步：点下面按钮保存 Cookie。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        } else {
                            Text("完成登录后会自动检测 Cookie：\(config.autoCookieNames.joined(separator: "、"))，齐全后自动保存。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        Button {
                            Task { await capture(auto: false) }
                        } label: {
                            HStack(spacing: 8) {
                                if isCapturing {
                                    ProgressView().tint(.white)
                                } else {
                                    Image(systemName: "checkmark.seal.fill")
                                }
                                Text("获取并保存 Cookie").font(.headline)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.white)
                        .background(Theme.gradient)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .disabled(isCapturing)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 8)
                    .background(.ultraThinMaterial)
                }
            }
        }
    }

    private var missingURLView: some View {
        VStack(spacing: 12) {
            Image(systemName: "safari")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("还没有设置网页地址")
                .font(.headline)
            Text("请关闭本页，在项目的「高级与网页获取」里填写登录网页地址，并开启「启用网页取 Cookie」。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.page)
    }

    private var normalizedURLString: String {
        var s = config.url.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return "" }
        let lower = s.lowercased()
        if !lower.hasPrefix("http://") && !lower.hasPrefix("https://") {
            s = "https://" + s
        }
        return s
    }

    @MainActor
    private func handle(_ event: WebViewEvent) {
        switch event {
        case .started:
            break
        case .finished:
            if !config.autoCookieNames.isEmpty && !didAutoSave {
                Task { await capture(auto: true) }
            }
        case .failed(let message):
            bannerIsError = true
            banner = "网页加载失败：\(message)"
        }
    }

    @MainActor
    private func capture(auto: Bool) async {
        guard !isCapturing, let webView = holder.webView else { return }
        isCapturing = true
        defer { isCapturing = false }

        let cookies: [HTTPCookie] = await withCheckedContinuation { cont in
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { list in
                cont.resume(returning: list)
            }
        }

        let host = (URL(string: normalizedURLString)?.host ?? "").lowercased()
        let filterRaw = config.domainFilter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = cookies.filter { c in
            if c.name.isEmpty { return false }
            if !filterRaw.isEmpty {
                return c.domain.lowercased().contains(filterRaw)
            }
            if host.isEmpty { return true }
            let d = c.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            return host == d || host.hasSuffix("." + d) || d.hasSuffix("." + host) || host.contains(d)
        }

        guard !filtered.isEmpty else {
            bannerIsError = true
            banner = "还没有捕获到 Cookie，请先完成登录再试"
            return
        }

        let nameSet = Set(filtered.map { $0.name })
        if auto {
            let required = config.autoCookieNames
            guard !required.isEmpty, required.allSatisfy({ nameSet.contains($0) }), !didAutoSave else { return }
            didAutoSave = true
        }

        let string = filtered.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
        onSaved(string, Array(nameSet).sorted())

        bannerIsError = false
        let preview = filtered.prefix(5).map { $0.name }.joined(separator: "、")
        banner = "已保存 \(filtered.count) 个 Cookie：\(preview)"
        try? await Task.sleep(nanoseconds: 900_000_000)
        dismiss()
    }
}

struct WebView: UIViewRepresentable {
    let urlString: String
    let reloadToken: Int
    let holder: WebViewHolder
    let onEvent: (WebViewEvent) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = WKWebsiteDataStore.default()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.customUserAgent = nil
        holder.webView = webView
        context.coordinator.lastReloadToken = reloadToken
        context.coordinator.lastURLString = urlString
        if let url = URL(string: urlString) {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if context.coordinator.lastReloadToken != reloadToken || context.coordinator.lastURLString != urlString {
            context.coordinator.lastReloadToken = reloadToken
            context.coordinator.lastURLString = urlString
            if let url = URL(string: urlString) {
                uiView.load(URLRequest(url: url))
            }
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        private let parent: WebView
        var lastReloadToken: Int = -1
        var lastURLString: String = ""

        init(_ parent: WebView) {
            self.parent = parent
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            parent.onEvent(.started(webView.url?.absoluteString ?? parent.urlString))
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            parent.onEvent(.finished(webView.url?.absoluteString ?? parent.urlString))
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            parent.onEvent(.failed(error.localizedDescription))
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            parent.onEvent(.failed(error.localizedDescription))
        }
    }
}
