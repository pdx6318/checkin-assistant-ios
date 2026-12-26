import Foundation
import JavaScriptCore

struct ScriptNotification: Codable, Hashable {
    var title: String = ""
    var subtitle: String = ""
    var body: String = ""
}

struct ScriptRunOutput {
    var logs: [String] = []
    var notifications: [ScriptNotification] = []
    var variables: [String: String] = [:]
    var finishValue: String = ""
    var error: String? = nil
    var durationMs: Int = 0
}

/// 与 JS 回调共享的非隔离状态（C block 会直接读写这里，避免跨 actor 访问）
final class ScriptBridge {
    var prefs: [String: String] = [:]
    var logs: [String] = []
    var notifications: [ScriptNotification] = []
    var finishValue: String = ""
    var finished: Bool = false
    var onFetch: ((Int, String) -> Void)?
    var onSetTimeout: ((Int, Double) -> Void)?
    var onClearTimeout: ((Int) -> Void)?
    var onDone: ((String) -> Void)?
}

/// 圈X 脚本运行器：基于系统 JavaScriptCore，提供 $task.fetch / $notify / $prefs / $done / setTimeout / console
@MainActor
final class ScriptRunner {
    private let protocolClasses: [AnyClass]?
    private var context: JSContext?
    private var bridge = ScriptBridge()
    private var client: HTTPClient?
    private var continuation: CheckedContinuation<ScriptRunOutput, Never>?
    private var inFlight = 0
    private var fetchCount = 0
    private var pendingTimers: Set<Int> = []
    private var timeoutItem: DispatchWorkItem?
    private var idleItem: DispatchWorkItem?
    private var finished = false
    private var startTime = Date()

    init(protocolClasses: [AnyClass]? = nil) {
        self.protocolClasses = protocolClasses
    }

    func run(script: String, variables: [String: String], allowInsecure: Bool) async -> ScriptRunOutput {
        startTime = Date()
        finished = false
        inFlight = 0
        fetchCount = 0
        pendingTimers = []
        continuation = nil
        timeoutItem?.cancel()
        timeoutItem = nil
        idleItem?.cancel()
        idleItem = nil

        let newBridge = ScriptBridge()
        newBridge.prefs = variables
        bridge = newBridge

        let http = HTTPClient(allowInsecure: allowInsecure, protocolClasses: protocolClasses)
        client = http

        guard let ctx = JSContext() else {
            http.finish()
            client = nil
            return ScriptRunOutput(logs: ["❌ 无法创建 JS 运行环境"], variables: variables, error: "JavaScriptCore 初始化失败", durationMs: 0)
        }
        context = ctx
        ctx.exceptionHandler = { _, exception in
            let msg = exception?.toString() ?? "未知 JS 异常"
            newBridge.logs.append("⚠️ JS 异常: \(msg)")
        }
        installShims(in: ctx, bridge: newBridge)

        return await withCheckedContinuation { (cont: CheckedContinuation<ScriptRunOutput, Never>) in
            self.continuation = cont
            _ = ctx.evaluateScript(script, withSourceURL: URL(string: "checkin-script.js"))
            if newBridge.finished {
                // $done 已在同步阶段调用；handleDone 的 Task 会立即收尾
                return
            }
            if let exc = ctx.exception {
                let msg = exc.toString() ?? "脚本语法错误"
                self.finishRun(error: msg)
                return
            }
            let item = DispatchWorkItem { [weak self] in
                Task { @MainActor in self?.finishRun(error: "脚本执行超时（120 秒）") }
            }
            self.timeoutItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 120, execute: item)
            self.scheduleIdleCheck()
        }
    }

    // MARK: - 运行结束

    private func handleDone(_ value: String) {
        bridge.finishValue = value
        finishRun(error: nil)
    }

    private func finishRun(error: String?) {
        guard !finished else { return }
        finished = true
        timeoutItem?.cancel()
        timeoutItem = nil
        idleItem?.cancel()
        idleItem = nil
        client?.finish()
        client = nil
        let out = ScriptRunOutput(
            logs: bridge.logs,
            notifications: bridge.notifications,
            variables: bridge.prefs,
            finishValue: bridge.finishValue,
            error: error,
            durationMs: Int(Date().timeIntervalSince(startTime) * 1000)
        )
        if let cont = continuation {
            continuation = nil
            cont.resume(returning: out)
        }
    }

    /// 脚本执行完但没有 $done、也没有在途请求/定时器时，等一小段时间后收尾
    private func scheduleIdleCheck() {
        guard !finished else { return }
        idleItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self = self, !self.finished else { return }
                if self.inFlight == 0 && self.pendingTimers.isEmpty {
                    self.finishRun(error: nil)
                }
            }
        }
        idleItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: item)
    }

    // MARK: - 网络桥接

    private func handleFetch(id: Int, payload: String) {
        guard !finished else { return }
        inFlight += 1
        fetchCount += 1
        guard fetchCount <= 80 else {
            finishFetchScript(id: id, error: "请求次数超过上限（80 次）")
            return
        }
        guard let data = payload.data(using: .utf8),
              let objAny = try? JSONSerialization.jsonObject(with: data),
              let obj = objAny as? [String: Any],
              let urlStr = obj["url"] as? String,
              let url = URL(string: urlStr), url.scheme != nil, url.host != nil else {
            finishFetchScript(id: id, error: "无效的请求地址或参数")
            return
        }
        let method = (obj["method"] as? String ?? "GET").uppercased()
        var headers: [String: String] = [:]
        if let h = obj["headers"] as? [String: Any] {
            for (k, v) in h {
                if let s = v as? String {
                    headers[k] = s
                } else if !(v is NSNull) {
                    headers[k] = String(describing: v)
                }
            }
        }
        let bodyStr = obj["body"] as? String ?? ""
        let bodyData = bodyStr.isEmpty ? nil : bodyStr.data(using: .utf8)
        guard let currentClient = client else {
            finishFetchScript(id: id, error: "网络未初始化")
            return
        }
        Task { @MainActor [weak self] in
            let res = await currentClient.send(url: url, method: method, headers: headers, body: bodyData)
            guard let self = self, !self.finished else { return }
            if let err = res.error {
                self.finishFetchScript(id: id, error: err)
            } else {
                self.finishFetchScript(id: id, response: res)
            }
            self.scheduleIdleCheck()
        }
    }

    private func finishFetchScript(id: Int, response: HTTPResult) {
        let payload: [String: Any] = [
            "statusCode": response.statusCode,
            "headers": response.headers,
            "body": response.bodyText
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else {
            finishFetchScript(id: id, error: "响应序列化失败")
            return
        }
        finishFetchScript(id: id, jsonPayload: json)
    }

    private func finishFetchScript(id: Int, error: String) {
        let payload: [String: Any] = ["error": error]
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else {
            finishFetchScript(id: id, jsonPayload: "{\"error\":\"网络请求失败\"}")
            return
        }
        finishFetchScript(id: id, jsonPayload: json)
    }

    private func finishFetchScript(id: Int, jsonPayload: String) {
        inFlight = max(0, inFlight - 1)
        guard !finished, let ctx = context else { return }
        let literal = Self.jsStringLiteral(jsonPayload)
        _ = ctx.evaluateScript("if (typeof __nativeFetchFinish === 'function') { __nativeFetchFinish(\(id), \(literal)); }")
        if let exc = ctx.exception {
            bridge.logs.append("⚠️ JS 回调异常: \(exc.toString() ?? "未知")")
            ctx.exception = nil
        }
    }

    static func jsStringLiteral(_ s: String) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: [s]),
           let str = String(data: data, encoding: .utf8), str.count >= 2 {
            return String(str.dropFirst().dropLast())
        }
        return "\"\""
    }

    // MARK: - 定时器桥接

    private func scheduleTimer(id: Int, ms: Double) {
        guard !finished else { return }
        pendingTimers.insert(id)
        let delay = max(0, ms) / 1000.0
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            Task { @MainActor in self?.fireTimer(id: id) }
        }
    }

    private func fireTimer(id: Int) {
        pendingTimers.remove(id)
        guard !finished, let ctx = context else { return }
        _ = ctx.evaluateScript("if (typeof __fireTimer === 'function') { __fireTimer(\(id)); }")
        if let exc = ctx.exception {
            bridge.logs.append("⚠️ 定时回调异常: \(exc.toString() ?? "未知")")
            ctx.exception = nil
        }
        scheduleIdleCheck()
    }

    // MARK: - JS 环境

    private func installShims(in ctx: JSContext, bridge: ScriptBridge) {
        bridge.onFetch = { [weak self] id, payload in
            Task { @MainActor in self?.handleFetch(id: id, payload: payload) }
        }
        bridge.onSetTimeout = { [weak self] id, ms in
            Task { @MainActor in self?.scheduleTimer(id: id, ms: ms) }
        }
        bridge.onClearTimeout = { [weak self] id in
            Task { @MainActor in self?.pendingTimers.remove(id) }
        }
        bridge.onDone = { [weak self] value in
            Task { @MainActor in self?.handleDone(value) }
        }

        let fetchStart: @convention(block) (Int, String) -> Void = { id, payload in
            bridge.onFetch?(id, payload)
        }
        ctx.setObject(unsafeBitCast(fetchStart, to: AnyObject.self), forKeyedSubscript: "__nativeFetchStart" as NSString)

        let prefGet: @convention(block) (String) -> String = { key in
            bridge.prefs[key] ?? ""
        }
        ctx.setObject(unsafeBitCast(prefGet, to: AnyObject.self), forKeyedSubscript: "__nativePrefGet" as NSString)

        let prefSet: @convention(block) (String, String) -> Void = { key, value in
            bridge.prefs[key] = value
        }
        ctx.setObject(unsafeBitCast(prefSet, to: AnyObject.self), forKeyedSubscript: "__nativePrefSet" as NSString)

        let prefRemove: @convention(block) (String) -> Void = { key in
            bridge.prefs.removeValue(forKey: key)
        }
        ctx.setObject(unsafeBitCast(prefRemove, to: AnyObject.self), forKeyedSubscript: "__nativePrefRemove" as NSString)

        let notifyBlock: @convention(block) (String, String, String) -> Void = { title, subtitle, body in
            bridge.notifications.append(ScriptNotification(title: title, subtitle: subtitle, body: body))
        }
        ctx.setObject(unsafeBitCast(notifyBlock, to: AnyObject.self), forKeyedSubscript: "__nativeNotify" as NSString)

        let doneBlock: @convention(block) (String) -> Void = { value in
            bridge.finished = true
            bridge.finishValue = value
            bridge.onDone?(value)
        }
        ctx.setObject(unsafeBitCast(doneBlock, to: AnyObject.self), forKeyedSubscript: "__nativeDone" as NSString)

        let logBlock: @convention(block) (String) -> Void = { line in
            bridge.logs.append(line)
        }
        ctx.setObject(unsafeBitCast(logBlock, to: AnyObject.self), forKeyedSubscript: "__nativeLog" as NSString)

        let timerBlock: @convention(block) (Int, Double) -> Void = { id, ms in
            bridge.onSetTimeout?(id, ms)
        }
        ctx.setObject(unsafeBitCast(timerBlock, to: AnyObject.self), forKeyedSubscript: "__nativeSetTimeout" as NSString)

        let clearTimerBlock: @convention(block) (Int) -> Void = { id in
            bridge.onClearTimeout?(id)
        }
        ctx.setObject(unsafeBitCast(clearTimerBlock, to: AnyObject.self), forKeyedSubscript: "__nativeClearTimeout" as NSString)

        _ = ctx.evaluateScript(Self.shimSource)
        if let exc = ctx.exception {
            bridge.logs.append("⚠️ 初始化脚本环境失败: \(exc.toString() ?? "未知")")
            ctx.exception = nil
        }
    }

    private static let shimSource = """
    var __fetchSeq = 0;
    var __fetchPending = {};
    var __timerSeq = 0;
    var __timers = {};
    var $task = {
      fetch: function(req) {
        return new Promise(function(resolve, reject) {
          var id = ++__fetchSeq;
          __fetchPending[id] = { resolve: resolve, reject: reject };
          try {
            req = req || {};
            var headers = {};
            if (req.headers) {
              for (var k in req.headers) {
                if (Object.prototype.hasOwnProperty.call(req.headers, k)) { headers[k] = String(req.headers[k]); }
              }
            }
            var body = '';
            if (req.body !== undefined && req.body !== null) {
              body = typeof req.body === 'string' ? req.body : JSON.stringify(req.body);
            }
            __nativeFetchStart(id, JSON.stringify({ url: String(req.url || ''), method: String(req.method || 'GET'), headers: headers, body: body }));
          } catch (e) {
            delete __fetchPending[id];
            reject({ error: String(e) });
          }
        });
      }
    };
    function __nativeFetchFinish(id, payloadJson) {
      var p = __fetchPending[id];
      if (!p) return;
      delete __fetchPending[id];
      var resp = null;
      try { resp = JSON.parse(payloadJson); } catch (e) { resp = { error: '响应解析失败' }; }
      if (resp && resp.error) { p.reject({ error: String(resp.error) }); }
      else { p.resolve({ statusCode: resp.statusCode, headers: resp.headers || {}, body: resp.body || '' }); }
    }
    var $prefs = {
      valueForKey: function(k) { return __nativePrefGet(String(k)); },
      setValueForKey: function(v, k) { __nativePrefSet(String(k), String(v)); return true; },
      removeValueForKey: function(k) { __nativePrefRemove(String(k)); },
      removeAllValues: function() {}
    };
    function $notify(title, subtitle, body) {
      __nativeNotify(title === undefined || title === null ? '' : String(title), subtitle === undefined || subtitle === null ? '' : String(subtitle), body === undefined || body === null ? '' : String(body));
    }
    function $done(value) {
      var s = '';
      if (value !== undefined && value !== null) {
        if (typeof value === 'string') { s = value; }
        else { try { s = JSON.stringify(value); } catch (e) { s = String(value); } }
      }
      __nativeDone(s === undefined ? '' : s);
    }
    function setTimeout(fn, ms) {
      var id = ++__timerSeq;
      __timers[id] = fn;
      __nativeSetTimeout(id, Number(ms) || 0);
      return id;
    }
    function clearTimeout(id) { delete __timers[id]; __nativeClearTimeout(Number(id)); }
    function __fireTimer(id) {
      var fn = __timers[id];
      if (!fn) return;
      delete __timers[id];
      try { fn(); } catch (e) { __nativeLog('定时回调异常: ' + e); }
    }
    function __fmtArgs(args) {
      var out = [];
      for (var i = 0; i < args.length; i++) {
        var v = args[i];
        if (v === undefined) { out.push('undefined'); }
        else if (v === null) { out.push('null'); }
        else if (typeof v === 'object') { try { out.push(JSON.stringify(v)); } catch (e) { out.push(String(v)); } }
        else { out.push(String(v)); }
      }
      return out.join(' ');
    }
    var console = {
      log: function() { __nativeLog(__fmtArgs(arguments)); },
      warn: function() { __nativeLog('[warn] ' + __fmtArgs(arguments)); },
      error: function() { __nativeLog('[error] ' + __fmtArgs(arguments)); }
    };
    """
}
