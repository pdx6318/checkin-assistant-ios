import XCTest
@testable import CheckinAssistant

// MARK: - Mock URLProtocol

final class MockURLProtocol: URLProtocol {
    struct MockResponse {
        var status: Int
        var headers: [String: String]
        var body: String
    }

    static var handler: ((URLRequest) throws -> MockResponse)?
    static var log: [URLRequest] = []

    static func reset() {
        handler = nil
        log = []
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        MockURLProtocol.log.append(request)
        guard let handler = MockURLProtocol.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        do {
            let mock = try handler(request)
            guard let url = request.url,
                  let response = HTTPURLResponse(url: url, statusCode: mock.status, httpVersion: "HTTP/1.1", headerFields: mock.headers) else {
                client?.urlProtocol(self, didFailWithError: URLError(.cannotParseResponse))
                return
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(mock.body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

extension URLRequest {
    var mockBody: String {
        if let data = httpBody {
            return String(data: data, encoding: .utf8) ?? ""
        }
        guard let stream = httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 4096
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let read = stream.read(buffer, maxLength: bufferSize)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return String(data: data, encoding: .utf8) ?? ""
    }
}

@MainActor
final class EngineTests: XCTestCase {

    // MARK: - 石油式：签到 + 查任务 + 循环完成未完成任务

    func testPetroleumPipelineFlow() async {
        MockURLProtocol.reset()
        var taskBodies: [String] = []
        MockURLProtocol.handler = { request in
            let url = request.url?.absoluteString ?? ""
            let body = request.mockBody
            if url.contains("/points/api/obtainPoints") {
                if body.contains("CONSECUTIVE_SIGN_IN") {
                    return MockURLProtocol.MockResponse(status: 200, headers: [:], body: "{\"code\":1,\"message\":\"ok\",\"data\":{\"consecutiveDays\":3,\"pointsValue\":5}}")
                }
                taskBodies.append(body)
                return MockURLProtocol.MockResponse(status: 200, headers: [:], body: "{\"code\":1,\"message\":\"\",\"data\":{}}")
            }
            if url.contains("/points/rule/queryDailyTask") {
                return MockURLProtocol.MockResponse(status: 200, headers: [:], body: """
                {"code":1,"data":[
                  {"taskName":"浏览任务","eventCode":"TASK_A","pointsValue":10,"finishedStatus":2,"promotionLink":"/pages/a"},
                  {"taskName":"已完成任务","eventCode":"TASK_B","pointsValue":5,"finishedStatus":1,"promotionLink":"/pages/b"},
                  {"taskName":"分享任务","eventCode":"PROMOTION_SHARE","pointsValue":20,"finishedStatus":2}
                ]}
                """)
            }
            return MockURLProtocol.MockResponse(status: 404, headers: [:], body: "not found")
        }

        var p = CheckinProject()
        p.name = "石油"
        p.variables = [
            Variable(key: "token", value: "eyJhbGciOiJIUzI1NiJ9.eyJleHAiOjQxMDI0NDQ4MDB9.sig", note: ""),
            Variable(key: "memberId", value: "M1", note: ""),
            Variable(key: "memberName", value: "测试用户", note: ""),
            Variable(key: "mobilePhone", value: "13800000000", note: ""),
            Variable(key: "memberCode", value: "13800000000", note: ""),
            Variable(key: "unionId", value: "U1", note: "")
        ]
        p.credential = CredentialState(variableName: "token", required: true)
        let common = [KeyValue(key: "authorization", value: "BEARER {{token}}"), KeyValue(key: "content-type", value: "application/json")]
        let signRules = StepRules(success: [Condition(path: "code", op: .equals, value: "1")],
                                  alreadyDone: [Condition(path: "code", op: .equals, value: "0")],
                                  messagePaths: ["message", "msg"],
                                  successTemplate: "✅ 签到成功！连续{{res.data.consecutiveDays}}天 +{{res.data.pointsValue}}豆",
                                  alreadyTemplate: "今日已签到{{res.message|}}")
        let sign = ActionStep(kind: .http, name: "每日签到", method: "POST", url: "https://points.test/points/api/obtainPoints",
                              headers: common,
                              body: "{\"eventCode\":\"CONSECUTIVE_SIGN_IN\",\"memberId\":\"{{memberId}}\",\"memberName\":\"{{memberName}}\"}",
                              delayAfterMs: 0, rules: signRules)
        var query = ActionStep(kind: .http, name: "查询每日任务", method: "GET", url: "https://points.test/points/rule/queryDailyTask?memberId={{memberId}}", headers: common,
                               rules: StepRules(success: [Condition(path: "code", op: .equals, value: "1")], messagePaths: ["message", "msg"], successTemplate: "已获取任务列表"))
        query.continueOnFailure = true
        let taskRules = StepRules(success: [Condition(path: "code", op: .equals, value: "1")],
                                  alreadyDone: [Condition(path: "code", op: .equals, value: "0")],
                                  successTemplate: "✅ {{item.taskName}} 完成！+{{item.pointsValue}}豆",
                                  alreadyTemplate: "{{item.taskName}} 已完成{{res.message|}}")
        let child = ActionStep(kind: .http, name: "执行任务", method: "POST", url: "https://points.test/points/api/obtainPoints", headers: common,
                               body: "{\"eventCode\":\"{{item.eventCode}}\",\"promotionLink\":\"{{item.promotionLink|/}}\",\"memberCode\":\"{{memberCode}}\",\"taskName\":\"{{item.taskName}}\"}",
                               delayAfterMs: 0, rules: taskRules)
        var loop = ActionStep(kind: .forEach, name: "自动完成每日任务")
        loop.arrayPath = "data"
        loop.filterPath = "finishedStatus"
        loop.filterValue = "2"
        loop.children = [child]
        p.steps = [sign, query, loop]

        let engine = CheckinEngine(protocolClasses: [MockURLProtocol.self])
        let result = await engine.run(project: p, trigger: "test")

        XCTAssertEqual(result.summary.status, .success)
        XCTAssertTrue(result.summary.headline.contains("连续3天"), "headline=\(result.summary.headline)")
        // 1 次签到 + 1 次查任务 + 2 次任务（TASK_A、PROMOTION_SHARE；TASK_B 被过滤）
        XCTAssertEqual(MockURLProtocol.log.count, 4)
        XCTAssertEqual(taskBodies.count, 2)
        XCTAssertTrue(taskBodies[0].contains("\"eventCode\":\"TASK_A\""))
        XCTAssertTrue(taskBodies[0].contains("\"promotionLink\":\"/pages/a\""))
        XCTAssertTrue(taskBodies[1].contains("\"eventCode\":\"PROMOTION_SHARE\""))
        XCTAssertTrue(taskBodies[1].contains("\"promotionLink\":\"/\""), "缺失字段应使用默认值 /")
        XCTAssertTrue(taskBodies[1].contains("\"memberCode\":\"13800000000\""))
        XCTAssertFalse(taskBodies.contains(where: { $0.contains("TASK_B") }))

        // 日志：签到、查任务、2 次子任务、循环汇总 = 5 条
        XCTAssertEqual(result.summary.stepLogs.count, 5)
        XCTAssertEqual(result.summary.stepLogs.first?.outcome, .success)
        XCTAssertTrue(result.summary.stepLogs.contains(where: { $0.message.contains("浏览任务 完成") }))
        XCTAssertTrue(result.summary.stepLogs.last?.message.contains("共 2 项") ?? false)
        // token 是 JWT，应识别出过期时间
        XCTAssertNotNil(result.credential?.expiresAt)
        // 认证头模板渲染正确
        let auth = MockURLProtocol.log.first?.value(forHTTPHeaderField: "authorization")
        XCTAssertEqual(auth, "BEARER eyJhbGciOiJIUzI1NiJ9.eyJleHAiOjQxMDI0NDQ4MDB9.sig")
    }

    // MARK: - 机场式：登录捕获 Cookie → 携带 Cookie 签到

    func testLoginCookieCaptureFlow() async {
        MockURLProtocol.reset()
        var checkinCookieHeader = ""
        var loginBody = ""
        MockURLProtocol.handler = { request in
            let url = request.url?.absoluteString ?? ""
            if url.hasSuffix("/auth/login") {
                loginBody = request.mockBody
                return MockURLProtocol.MockResponse(
                    status: 200,
                    headers: ["Set-Cookie": "email=a%40b.com; Path=/; HttpOnly, uid=42; Path=/, key=secret; Expires=Wed, 21 Oct 2026 07:28:00 GMT; Path=/, expire_in=2026-12-31"],
                    body: "{\"ret\":1,\"msg\":\"登录成功\"}"
                )
            }
            if url.hasSuffix("/user/checkin") {
                checkinCookieHeader = request.value(forHTTPHeaderField: "Cookie") ?? ""
                return MockURLProtocol.MockResponse(status: 200, headers: [:], body: "{\"ret\":1,\"msg\":\"签到成功，获得 1024 MB 流量\"}")
            }
            return MockURLProtocol.MockResponse(status: 404, headers: [:], body: "")
        }

        var p = CheckinProject()
        p.variables = [
            Variable(key: "loginURL", value: "https://mock.test/auth/login", note: ""),
            Variable(key: "checkinURL", value: "https://mock.test/user/checkin", note: ""),
            Variable(key: "email", value: "a@b.com", note: ""),
            Variable(key: "passwd", value: "p@ss word", note: "")
        ]
        p.credential = CredentialState(variableName: "cookie", required: false)
        let loginRules = StepRules(success: [Condition(path: "$status", op: .equals, value: "200")], successTemplate: "登录成功，已自动捕获 Cookie", headline: false)
        let login = ActionStep(kind: .http, name: "登录获取 Cookie", method: "POST", url: "{{loginURL}}",
                               headers: [KeyValue(key: "Content-Type", value: "application/x-www-form-urlencoded")],
                               body: "email={{urlencode:email}}&passwd={{urlencode:passwd}}&rhhs=",
                               delayAfterMs: 0, captureCookies: true, cookieVariable: "cookie", rules: loginRules)
        let checkinRules = StepRules(success: [Condition(path: "ret", op: .equals, value: "1")],
                                     alreadyDone: [Condition(path: "ret", op: .equals, value: "0"), Condition(path: "$raw", op: .regex, value: "已.*签到|签到过|已经")],
                                     expired: [Condition(path: "ret", op: .equals, value: "0"), Condition(path: "$raw", op: .regex, value: "登录|过期|失效")],
                                     messagePaths: ["msg", "message"],
                                     successTemplate: "{{res.msg|签到成功}}",
                                     alreadyTemplate: "{{res.msg|今日已完成}}")
        let checkin = ActionStep(kind: .http, name: "每日签到", method: "POST", url: "{{checkinURL}}",
                                 headers: [KeyValue(key: "Cookie", value: "{{cookie}}"), KeyValue(key: "Content-Type", value: "application/x-www-form-urlencoded")],
                                 body: "", delayAfterMs: 0, rules: checkinRules)
        p.steps = [login, checkin]

        let engine = CheckinEngine(protocolClasses: [MockURLProtocol.self])
        let result = await engine.run(project: p, trigger: "test")

        XCTAssertEqual(result.summary.status, .success)
        XCTAssertEqual(result.summary.headline, "签到成功，获得 1024 MB 流量", "headline=\(result.summary.headline)")
        XCTAssertEqual(loginBody, "email=a%40b.com&passwd=p%40ss%20word&rhhs=")
        XCTAssertEqual(checkinCookieHeader, "email=a%40b.com; uid=42; key=secret; expire_in=2026-12-31")
        XCTAssertEqual(result.variables["cookie"], "email=a%40b.com; uid=42; key=secret; expire_in=2026-12-31")
        XCTAssertNotNil(result.credential?.capturedAt)
        XCTAssertFalse(result.credential?.expiredFlag ?? true)
        XCTAssertEqual(MockURLProtocol.log.count, 2)
        // 第二步日志的文案来自 res.msg
        XCTAssertEqual(result.summary.stepLogs.last?.message, "签到成功，获得 1024 MB 流量")
    }

    // MARK: - 凭证过期 / 未配置拦截 / 已完成

    func testExpiredResponseAndBlockedRerun() async {
        MockURLProtocol.reset()
        MockURLProtocol.handler = { _ in
            MockURLProtocol.MockResponse(status: 200, headers: [:], body: "{\"message\":\"登录已过期，请重新登录\"}")
        }
        var p = CheckinProject()
        p.variables = [Variable(key: "token", value: "old-token", note: "")]
        p.credential = CredentialState(variableName: "token", required: true)
        let rules = StepRules(expired: [Condition(path: "$raw", op: .contains, value: "登录已过期")], messagePaths: ["message"])
        p.steps = [ActionStep(kind: .http, name: "签到", method: "POST", url: "https://mock.test/checkin", rules: rules)]

        let engine = CheckinEngine(protocolClasses: [MockURLProtocol.self])
        let first = await engine.run(project: p, trigger: "test")
        XCTAssertEqual(first.summary.status, .expired)
        XCTAssertTrue(first.credential?.expiredFlag ?? false)
        XCTAssertEqual(first.credential?.lastReason, "登录已过期，请重新登录")
        XCTAssertEqual(MockURLProtocol.log.count, 1)

        // 用带过期标记的凭证重跑：应直接拦截，不再发请求
        p.credential = first.credential ?? p.credential
        let second = await engine.run(project: p, trigger: "test")
        XCTAssertEqual(second.summary.status, .expired)
        XCTAssertEqual(MockURLProtocol.log.count, 1)
        XCTAssertEqual(second.summary.stepLogs.first?.name, "凭证检查")
    }

    func testMissingCredentialBlocked() async {
        MockURLProtocol.reset()
        MockURLProtocol.handler = { _ in MockURLProtocol.MockResponse(status: 200, headers: [:], body: "{}") }
        var p = CheckinProject()
        p.variables = [Variable(key: "token", value: "", note: "")]
        p.credential = CredentialState(variableName: "token", required: true)
        p.steps = [ActionStep(kind: .http, name: "签到", method: "POST", url: "https://mock.test/checkin")]

        let engine = CheckinEngine(protocolClasses: [MockURLProtocol.self])
        let result = await engine.run(project: p, trigger: "test")
        XCTAssertEqual(result.summary.status, .missingCredential)
        XCTAssertEqual(MockURLProtocol.log.count, 0)
        XCTAssertTrue(result.summary.headline.contains("尚未配置"))
    }

    func testAlreadyDoneAndHttp401() async {
        MockURLProtocol.reset()
        var body = "{\"code\":0,\"message\":\"今日已签到\"}"
        MockURLProtocol.handler = { _ in MockURLProtocol.MockResponse(status: 200, headers: [:], body: body) }
        var p = CheckinProject()
        let rules = StepRules(success: [Condition(path: "code", op: .equals, value: "1")],
                              alreadyDone: [Condition(path: "code", op: .equals, value: "0")],
                              messagePaths: ["message", "msg"])
        p.steps = [ActionStep(kind: .http, name: "签到", method: "POST", url: "https://mock.test/checkin", rules: rules)]
        let engine = CheckinEngine(protocolClasses: [MockURLProtocol.self])

        let already = await engine.run(project: p, trigger: "test")
        XCTAssertEqual(already.summary.status, .alreadyDone)
        XCTAssertEqual(already.summary.headline, "今日已签到")

        // 401 自动视为凭证过期（未配置 required 也会标记）
        body = "{\"message\":\"unauthorized\"}"
        MockURLProtocol.handler = { _ in MockURLProtocol.MockResponse(status: 401, headers: [:], body: body) }
        let unauthorized = await engine.run(project: p, trigger: "test")
        XCTAssertEqual(unauthorized.summary.status, .expired)
        XCTAssertTrue(unauthorized.credential?.expiredFlag ?? false)
    }

    func testJavaScriptForEachPipelineRuleMismatchIsPartial() async {
        // 第一步成功、第二步（continueOnFailure）失败 → 部分成功
        MockURLProtocol.reset()
        MockURLProtocol.handler = { request in
            let body = request.mockBody
            if body.contains("SIGN") {
                return MockURLProtocol.MockResponse(status: 200, headers: [:], body: "{\"code\":1}")
            }
            return MockURLProtocol.MockResponse(status: 200, headers: [:], body: "{\"code\":9,\"message\":\"活动已结束\"}")
        }
        var p = CheckinProject()
        let okRules = StepRules(success: [Condition(path: "code", op: .equals, value: "1")], messagePaths: ["message", "msg"])
        let sign = ActionStep(kind: .http, name: "签到", method: "POST", url: "https://mock.test/step1", body: "SIGN", rules: okRules)
        var task = ActionStep(kind: .http, name: "任务", method: "POST", url: "https://mock.test/step2", body: "TASK", rules: okRules)
        task.continueOnFailure = true
        p.steps = [sign, task]
        let engine = CheckinEngine(protocolClasses: [MockURLProtocol.self])
        let result = await engine.run(project: p, trigger: "test")
        XCTAssertEqual(result.summary.status, .partial)
        XCTAssertEqual(result.summary.stepLogs.last?.message, "活动已结束")
    }

    // MARK: - JS 脚本引擎（圈X 兼容）

    private func makeScriptProject(script: String, variables: [Variable]) -> CheckinProject {
        var p = CheckinProject()
        p.name = "JS 测试"
        p.engine = .script
        p.script = script
        p.variables = variables
        p.credential = CredentialState(variableName: "token", required: true)
        return p
    }

    func testScriptFetchNotifyPrefsDone() async {
        MockURLProtocol.reset()
        var sentToken = ""
        var sentBody = ""
        MockURLProtocol.handler = { request in
            sentToken = request.value(forHTTPHeaderField: "X-Token") ?? ""
            sentBody = request.mockBody
            return MockURLProtocol.MockResponse(status: 200, headers: [:], body: "{\"code\":1,\"message\":\"ok\"}")
        }
        let script = """
        var token = $prefs.valueForKey('token');
        $task.fetch({
          url: 'https://mock.test/api/checkin',
          method: 'POST',
          headers: { 'X-Token': token, 'Content-Type': 'application/json' },
          body: JSON.stringify({ a: 1 })
        }).then(function(res) {
          console.log('status=' + res.statusCode + ' body=' + res.body);
          if (res.statusCode === 200) {
            $prefs.setValueForKey('newtoken', 'token');
            $notify('测试签到', '✅ 签到成功', res.body);
          } else {
            $notify('测试签到', '❌ 签到失败', res.body);
          }
          $done();
        }).catch(function(err) {
          $notify('测试签到', '❌ 请求失败', String(err && err.error || err));
          $done();
        });
        """
        let p = makeScriptProject(script: script, variables: [Variable(key: "token", value: "oldtoken", note: "")])
        let engine = CheckinEngine(protocolClasses: [MockURLProtocol.self])
        let result = await engine.run(project: p, trigger: "test")

        XCTAssertEqual(sentToken, "oldtoken")
        XCTAssertTrue(sentBody.contains("\"a\":1"))
        XCTAssertEqual(result.summary.status, .success)
        XCTAssertEqual(result.summary.headline, "✅ 签到成功")
        XCTAssertEqual(result.variables["token"], "newtoken")
        XCTAssertTrue(result.summary.detail.contains("测试签到"))
        XCTAssertTrue(result.summary.detail.contains("签到成功"))
        XCTAssertEqual(result.summary.stepLogs.count, 1)
        XCTAssertTrue(result.summary.stepLogs[0].detail.contains("status=200"))
    }

    func testScriptExpiredKeyword() async {
        MockURLProtocol.reset()
        MockURLProtocol.handler = { _ in MockURLProtocol.MockResponse(status: 200, headers: [:], body: "{\"message\":\"登录已过期\"}") }
        let script = """
        $task.fetch({ url: 'https://mock.test/api', method: 'POST', headers: { 'token': $prefs.valueForKey('token') }, body: '' }).then(function(res) {
          $notify('返赞签到', '⚠️ token 失效', res.body);
          $done();
        });
        """
        let p = makeScriptProject(script: script, variables: [Variable(key: "token", value: "tok", note: "")])
        let engine = CheckinEngine(protocolClasses: [MockURLProtocol.self])
        let result = await engine.run(project: p, trigger: "test")
        XCTAssertEqual(result.summary.status, .expired)
        XCTAssertTrue(result.credential?.expiredFlag ?? false)
    }

    func testScriptSyncDoneWithoutToken() async {
        MockURLProtocol.reset()
        MockURLProtocol.handler = { _ in MockURLProtocol.MockResponse(status: 200, headers: [:], body: "{}") }
        let script = """
        $notify('返赞签到', '❌ 未获取到 token', '请先填写 token');
        $done();
        """
        let p = makeScriptProject(script: script, variables: [Variable(key: "token", value: "tok", note: "")])
        let engine = CheckinEngine(protocolClasses: [MockURLProtocol.self])
        let result = await engine.run(project: p, trigger: "test")
        XCTAssertEqual(result.summary.status, .failed)
        XCTAssertEqual(result.summary.headline, "❌ 未获取到 token")
        XCTAssertEqual(MockURLProtocol.log.count, 0)
    }

    func testScriptSetTimeoutChain() async {
        MockURLProtocol.reset()
        MockURLProtocol.handler = { request in
            MockURLProtocol.MockResponse(status: 200, headers: [:], body: "{\"path\":\"\(request.url?.path ?? "")\"}")
        }
        let script = """
        $task.fetch({ url: 'https://mock.test/one', method: 'GET' }).then(function(res) {
          console.log('first=' + res.body);
          setTimeout(function() {
            $task.fetch({ url: 'https://mock.test/two', method: 'GET' }).then(function(res2) {
              $notify('定时链', '✅ 第二步完成', res2.body);
              $done();
            });
          }, 80);
        });
        """
        let p = makeScriptProject(script: script, variables: [Variable(key: "token", value: "tok", note: "")])
        let engine = CheckinEngine(protocolClasses: [MockURLProtocol.self])
        let result = await engine.run(project: p, trigger: "test")
        XCTAssertEqual(MockURLProtocol.log.count, 2)
        XCTAssertEqual(MockURLProtocol.log.first?.url?.path, "/one")
        XCTAssertEqual(MockURLProtocol.log.last?.url?.path, "/two")
        XCTAssertEqual(result.summary.status, .success)
        XCTAssertEqual(result.summary.headline, "✅ 第二步完成")
        XCTAssertTrue(result.summary.stepLogs[0].detail.contains("first="))
    }

    func testScriptNetworkFailureRejectsPromise() async {
        MockURLProtocol.reset()
        MockURLProtocol.handler = nil // 触发 URLError
        let script = """
        $task.fetch({ url: 'https://mock.test/fail', method: 'GET' }).then(function(res) {
          $notify('测试', '✅ 不该到这里', '');
          $done();
        }).catch(function(err) {
          $notify('测试', '❌ 请求失败', String(err && err.error || err));
          $done();
        });
        """
        let p = makeScriptProject(script: script, variables: [Variable(key: "token", value: "tok", note: "")])
        let engine = CheckinEngine(protocolClasses: [MockURLProtocol.self])
        let result = await engine.run(project: p, trigger: "test")
        XCTAssertEqual(result.summary.status, .failed)
        XCTAssertTrue(result.summary.headline.contains("请求失败"))
    }
}
