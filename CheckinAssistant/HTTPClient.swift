import Foundation

struct HTTPResult {
    var statusCode: Int
    var headers: [String: String]
    var body: Data
    var bodyText: String
    var setCookies: [(name: String, value: String)]
    var error: String?
}

/// 可选：允许自签名 / 不受信任的 HTTPS 证书（很多小站 / IP 直连接口是自签证书）
final class InsecureTLSDelegate: NSObject, URLSessionDelegate {
    var allowInsecure: Bool = false

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if allowInsecure,
           challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }
}

/// 极简 HTTP 客户端：
/// - 不自动带 Cookie（避免不同项目互相污染），Cookie 完全由项目的变量 / Set-Cookie 捕获控制
/// - ephemeral 配置，不落盘缓存
/// - 可注入 URLProtocol（单元测试用）
final class HTTPClient {
    private let tlsDelegate = InsecureTLSDelegate()
    private var session: URLSession?

    init(allowInsecure: Bool = false, protocolClasses: [AnyClass]? = nil) {
        tlsDelegate.allowInsecure = allowInsecure
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 75
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpAdditionalHeaders = ["Accept-Language": "zh-CN,zh;q=0.9"]
        if let protocolClasses = protocolClasses, !protocolClasses.isEmpty {
            config.protocolClasses = protocolClasses
        }
        session = URLSession(configuration: config, delegate: tlsDelegate, delegateQueue: nil)
    }

    func send(url: URL, method: String, headers: [String: String], body: Data?) async -> HTTPResult {
        guard let session = session else {
            return HTTPResult(statusCode: 0, headers: [:], body: Data(), bodyText: "", setCookies: [], error: "网络已关闭")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 30
        for (k, v) in headers where !k.isEmpty {
            request.setValue(v, forHTTPHeaderField: k)
        }
        if let body = body, method != "GET", method != "HEAD" {
            request.httpBody = body
        }
        do {
            let (data, resp) = try await session.data(for: request)
            let http = resp as? HTTPURLResponse
            var lowerHeaders: [String: String] = [:]
            var rawHeaders: [String: String] = [:]
            if let h = http {
                for (k, v) in h.allHeaderFields {
                    let key = String(describing: k)
                    let val = String(describing: v)
                    lowerHeaders[key.lowercased()] = val
                    rawHeaders[key] = val
                }
            }
            let text = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .isoLatin1)
                ?? ""
            return HTTPResult(
                statusCode: http?.statusCode ?? 0,
                headers: lowerHeaders,
                body: data,
                bodyText: text,
                setCookies: CookieUtil.setCookies(from: rawHeaders),
                error: nil
            )
        } catch {
            return HTTPResult(statusCode: 0, headers: [:], body: Data(), bodyText: "", setCookies: [], error: error.localizedDescription)
        }
    }

    func finish() {
        session?.finishTasksAndInvalidate()
        session = nil
    }

    deinit {
        session?.invalidateAndCancel()
    }
}
