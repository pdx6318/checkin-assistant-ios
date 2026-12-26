import XCTest
@testable import CheckinAssistant

final class CoreLogicTests: XCTestCase {
    // MARK: - JSONPath

    func testJSONPathBasics() throws {
        let data = """
        {"code":1,"data":{"list":[{"name":"第一条","finishedStatus":2},{"name":"第二条","finishedStatus":1}],"user":{"id":12345,"flag":true,"ratio":1.5}},"message":"ok"}
        """.data(using: .utf8)!
        let obj = JSONPath.object(from: data)
        XCTAssertNotNil(obj)
        XCTAssertEqual(JSONPath.stringValue(JSONPath.value(at: "code", in: obj)), "1")
        XCTAssertEqual(JSONPath.stringValue(JSONPath.value(at: "$.data.list[0].name", in: obj)), "第一条")
        XCTAssertEqual(JSONPath.stringValue(JSONPath.value(at: "data.list[1].finishedStatus", in: obj)), "1")
        XCTAssertEqual(JSONPath.stringValue(JSONPath.value(at: "data.user.id", in: obj)), "12345")
        XCTAssertEqual(JSONPath.stringValue(JSONPath.value(at: "data.user.flag", in: obj)), "true")
        XCTAssertEqual(JSONPath.stringValue(JSONPath.value(at: "data.user.ratio", in: obj)), "1.5")
        XCTAssertNil(JSONPath.value(at: "data.missing.deep", in: obj))
        XCTAssertNil(JSONPath.value(at: "data.list[9].name", in: obj))
        XCTAssertEqual(JSONPath.stringValue(JSONPath.value(at: "[1]", in: [10, 20, 30])), "20")
    }

    func testJSONPathFlattenAndUnicodeUnescape() {
        let obj: [String: Any] = ["data": ["consecutiveDays": 3, "pointsValue": 5, "nested": ["a": "x"]], "message": "hi"]
        var out: [String: String] = [:]
        JSONPath.flatten(obj, prefix: "res", into: &out)
        XCTAssertEqual(out["res.data.consecutiveDays"], "3")
        XCTAssertEqual(out["res.data.pointsValue"], "5")
        XCTAssertEqual(out["res.data.nested.a"], "x")
        XCTAssertEqual(out["res.message"], "hi")

        XCTAssertEqual("\\u4eca\\u65e5\\u5df2\\u7b7e\\u5230".unescapingUnicodeSequences, "今日已签到")
        XCTAssertEqual("普通文本".unescapingUnicodeSequences, "普通文本")
        XCTAssertEqual("a\\u4e2db".unescapingUnicodeSequences, "a中b")
    }

    // MARK: - 模板

    func testTemplateRender() {
        // 取 UTC 正午，保证各时区下日期都是 2023-11-15
        let now = Date(timeIntervalSince1970: 1_700_049_600)
        let vars = ["token": "abc", "email": "a b@c.com", "msg": "带\"引号\"\n换行", "empty": ""]
        XCTAssertEqual(TemplateEngine.render("Bearer {{token}}", vars: vars, now: now), "Bearer abc")
        XCTAssertEqual(TemplateEngine.render("{{missing}}", vars: vars, now: now), "")
        XCTAssertEqual(TemplateEngine.render("{{missing|/}}", vars: vars, now: now), "/")
        XCTAssertEqual(TemplateEngine.render("{{empty|默认}}", vars: vars, now: now), "默认")
        XCTAssertEqual(TemplateEngine.render("email={{urlencode:email}}", vars: vars, now: now), "email=a%20b%40c.com")
        XCTAssertEqual(TemplateEngine.render("{{json:msg}}", vars: vars, now: now), "带\\\"引号\\\"\\n换行")
        XCTAssertEqual(TemplateEngine.render("{{base64:token}}", vars: vars, now: now), "YWJj")
        XCTAssertEqual(TemplateEngine.render("{{timestamp}}", vars: vars, now: now), "1700049600")
        XCTAssertEqual(TemplateEngine.render("{{date}}", vars: vars, now: now), "2023-11-15")
        XCTAssertEqual(TemplateEngine.render("{\"a\":\"{{token}}\",\"b\":\"{{missing|/}}\"}", vars: vars, now: now), "{\"a\":\"abc\",\"b\":\"/\"}")
    }

    // MARK: - 规则判定

    func testRuleClassify() {
        let json: [String: Any] = ["code": 0, "message": "今日已签到", "ret": 0, "msg": "\\u60a8\\u5df2\\u7ecf\\u7b7e\\u5230"]
        let ctx = RuleContext(json: json, rawBody: "{\"code\":0}", headers: ["set-cookie": "a=1"], statusCode: 200)

        // 成功
        let okRules = StepRules(success: [Condition(path: "code", op: .equals, value: "1")])
        let okCtx = RuleContext(json: ["code": 1, "data": ["points": 10]], rawBody: "{\"code\":1}", headers: [:], statusCode: 200)
        XCTAssertEqual(RuleEngine.classify(rules: okRules, in: okCtx, networkError: nil), .success)
        XCTAssertEqual(RuleEngine.classify(rules: okRules, in: ctx, networkError: nil), .failed)

        // 已完成
        let doneRules = StepRules(success: [Condition(path: "code", op: .equals, value: "1")],
                                  alreadyDone: [Condition(path: "code", op: .equals, value: "0")])
        XCTAssertEqual(RuleEngine.classify(rules: doneRules, in: ctx, networkError: nil), .alreadyDone)

        // 过期规则优先于成功规则
        let expRules = StepRules(success: [Condition(path: "ret", op: .equals, value: "1")],
                                 expired: [Condition(path: "$raw", op: .contains, value: "登录")])
        let expCtx = RuleContext(json: ["ret": 1], rawBody: "请先登录", headers: [:], statusCode: 200)
        XCTAssertEqual(RuleEngine.classify(rules: expRules, in: expCtx, networkError: nil), .expired)

        // HTTP 401 自动视为过期；默认 2xx 成功
        let emptyRules = StepRules(expired: [], messagePaths: [])
        XCTAssertEqual(RuleEngine.classify(rules: emptyRules, in: RuleContext(json: nil, rawBody: "", headers: [:], statusCode: 401), networkError: nil), .expired)
        XCTAssertEqual(RuleEngine.classify(rules: emptyRules, in: RuleContext(json: nil, rawBody: "", headers: [:], statusCode: 200), networkError: nil), .success)
        XCTAssertEqual(RuleEngine.classify(rules: emptyRules, in: RuleContext(json: nil, rawBody: "", headers: [:], statusCode: 500), networkError: nil), .failed)
        XCTAssertEqual(RuleEngine.classify(rules: emptyRules, in: RuleContext(json: nil, rawBody: "", headers: [:], statusCode: 200), networkError: "timeout"), .failed)

        // 正则 + 中文（含 \u 转义）
        let regexRule = StepRules(success: [Condition(path: "msg", op: .regex, value: "已经签到")])
        XCTAssertEqual(RuleEngine.classify(rules: regexRule, in: ctx, networkError: nil), .success)

        // 文案模板使用 res.* 与 item.*
        var merged = ["item.taskName": "浏览任务", "res.message": "成功"]
        XCTAssertEqual(RuleEngine.message(rules: StepRules(successTemplate: "{{item.taskName}} 完成"), outcome: .success, in: ctx, mergedVars: merged), "浏览任务 完成")
        XCTAssertEqual(RuleEngine.message(rules: StepRules(messagePaths: ["msg"]), outcome: .success, in: ctx, mergedVars: merged), "您已经签到")
        merged["res.message"] = "覆盖"
        XCTAssertEqual(RuleEngine.message(rules: StepRules(messagePaths: ["message"]), outcome: .alreadyDone, in: ctx, mergedVars: merged), "今日已签到")
    }

    func testRuleValueOperators() {
        let ctx = RuleContext(json: ["n": 5, "s": "abc", "empty": "", "zero": 0, "flag": true], rawBody: "raw", headers: ["x-id": "42"], statusCode: 201)
        XCTAssertTrue(RuleEngine.all([Condition(path: "$status", op: .equals, value: "201"), Condition(path: "header.x-id", op: .equals, value: "42")], in: ctx))
        XCTAssertTrue(RuleEngine.evaluate(Condition(path: "$raw", op: .equals, value: "raw"), in: ctx))
        XCTAssertTrue(RuleEngine.evaluate(Condition(path: "n", op: .gt, value: "3"), in: ctx))
        XCTAssertFalse(RuleEngine.evaluate(Condition(path: "n", op: .lt, value: "3"), in: ctx))
        XCTAssertTrue(RuleEngine.evaluate(Condition(path: "s", op: .contains, value: "b"), in: ctx))
        XCTAssertTrue(RuleEngine.evaluate(Condition(path: "s", op: .notContains, value: "z"), in: ctx))
        XCTAssertTrue(RuleEngine.evaluate(Condition(path: "missing", op: .notExists, value: ""), in: ctx))
        XCTAssertTrue(RuleEngine.evaluate(Condition(path: "n", op: .exists, value: ""), in: ctx))
        XCTAssertTrue(RuleEngine.evaluate(Condition(path: "flag", op: .truthy, value: ""), in: ctx))
        XCTAssertFalse(RuleEngine.evaluate(Condition(path: "zero", op: .truthy, value: ""), in: ctx))
        XCTAssertFalse(RuleEngine.evaluate(Condition(path: "empty", op: .truthy, value: ""), in: ctx))
        XCTAssertTrue(RuleEngine.evaluate(Condition(path: "n", op: .notEquals, value: "6"), in: ctx))
    }

    // MARK: - JWT

    private func makeJWT(exp: Int) -> String {
        func b64(_ s: String) -> String {
            Data(s.utf8).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
        let header = b64("{\"alg\":\"HS256\",\"typ\":\"JWT\"}")
        let payload = b64("{\"memberId\":\"abc\",\"exp\":\(exp)}")
        return header + "." + payload + ".signature_part"
    }

    func testJWTExpiration() {
        let exp = 1_900_000_000
        let token = makeJWT(exp: exp)
        XCTAssertEqual(JWT.expiration(from: token)?.timeIntervalSince1970, Double(exp))
        XCTAssertEqual(JWT.expiration(from: "BEARER " + token)?.timeIntervalSince1970, Double(exp))
        XCTAssertEqual(JWT.expiration(from: "Bearer " + token)?.timeIntervalSince1970, Double(exp))
        XCTAssertNil(JWT.expiration(from: "not-a-jwt"))
        XCTAssertNil(JWT.expiration(from: "abc.def.ghi"))
        XCTAssertNil(JWT.expiration(from: ""))

        var cred = CredentialState(variableName: "token", required: true)
        updateCredentialExpiry(&cred, vars: ["token": token], now: Date(timeIntervalSince1970: Double(exp) - 100))
        XCTAssertEqual(cred.expiresAt?.timeIntervalSince1970, Double(exp))
        XCTAssertFalse(cred.expiredFlag)
        updateCredentialExpiry(&cred, vars: ["token": token], now: Date(timeIntervalSince1970: Double(exp) + 10))
        XCTAssertTrue(cred.expiredFlag)
    }

    // MARK: - Cookie

    func testCookieParsing() {
        let merged = "email=a%40b.com; Path=/; HttpOnly, uid=42; Path=/, key=secret; Expires=Wed, 21 Oct 2026 07:28:00 GMT; Path=/, expire_in=2026-12-31"
        let cookies = CookieUtil.setCookies(from: ["Set-Cookie": merged])
        XCTAssertEqual(cookies.map { $0.name }, ["email", "uid", "key", "expire_in"])
        XCTAssertEqual(cookies.first(where: { $0.name == "email" })?.value, "a%40b.com")
        XCTAssertEqual(cookies.first(where: { $0.name == "key" })?.value, "secret")
        XCTAssertEqual(CookieUtil.header(from: cookies), "email=a%40b.com; uid=42; key=secret; expire_in=2026-12-31")

        let mergedCookie = CookieUtil.merge([("a", "1"), ("b", "2")], with: [("b", "3"), ("c", "4")])
        XCTAssertEqual(CookieUtil.header(from: mergedCookie), "a=1; b=3; c=4")
        XCTAssertTrue(CookieUtil.setCookies(from: ["set-cookie": "foo=bar"]).count == 1)
        XCTAssertTrue(CookieUtil.setCookies(from: [:]).isEmpty)
    }

    // MARK: - 凭证状态

    func testCredentialStatusAndTemplates() {
        var p = ProjectTemplates.blank.make()
        p.credential = CredentialState(variableName: "cookie", required: true)
        XCTAssertEqual(credentialStatus(of: p, now: Date()), .missing)

        p.credential.required = false
        XCTAssertEqual(credentialStatus(of: p, now: Date()), .none)

        p.variables = [Variable(key: "cookie", value: "a=1", note: "")]
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(credentialStatus(of: p, now: now), .ok)

        p.credential.expiresAt = now.addingTimeInterval(3600)
        if case .expiringSoon = credentialStatus(of: p, now: now) {
            // ok
        } else {
            XCTFail("应识别为即将过期")
        }
        XCTAssertNotNil(credentialWarningText(of: p, now: now))

        p.credential.expiresAt = now.addingTimeInterval(-1)
        XCTAssertEqual(credentialStatus(of: p, now: now), .expired)

        p.credential.expiresAt = now.addingTimeInterval(3 * 86400)
        XCTAssertEqual(credentialStatus(of: p, now: now), .ok)
        p.credential.expiredFlag = true
        XCTAssertEqual(credentialStatus(of: p, now: now), .expired)
    }

    // MARK: - 模板 & 持久化 & 导入导出

    func testBuiltinTemplatesAreValid() {
        let templates = ProjectTemplates.all
        XCTAssertEqual(templates.count, 6)
        for tpl in templates {
            let p = tpl.make()
            XCTAssertFalse(p.name.isEmpty, "模板 \(tpl.name) 应有项目名")
            if p.engine == .pipeline {
                XCTAssertFalse(p.steps.isEmpty, "模板 \(tpl.name) 应有步骤")
            } else {
                XCTAssertFalse(p.script.isEmpty, "脚本模板应有脚本")
            }
        }
        // 模板中不得硬编码任何真实凭据
        let all = ProjectTransfer.exportJSON(templates.map { $0.make() })
        XCTAssertFalse(all.contains("eyY3iOFdNtPCM9RfTDMclCguGnMLFaV0"))
        XCTAssertFalse(all.contains("scarln9379"))
        XCTAssertFalse(all.contains("362240145"))
        XCTAssertFalse(all.contains("orUc85HyP6qIJIc2XN8N7JdTLbjE"))
    }

    func testPersistenceAndTransfer() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("checkin-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmp) }
        var p = ProjectTemplates.fanzan.make()
        p.name = "测试项目"
        p.variables[0].value = "tok-123"
        let ok = ProjectFile.save([p], to: tmp)
        XCTAssertTrue(ok)
        let loaded = ProjectFile.load(from: tmp)
        XCTAssertEqual(loaded.count, 1)
        XCTAssertEqual(loaded.first?.name, "测试项目")
        XCTAssertEqual(loaded.first?.variables.first?.value, "tok-123")
        XCTAssertEqual(loaded.first?.steps.count, 2)

        // 导出 / 导入
        let text = ProjectTransfer.exportJSON([p])
        let decoded = try? ProjectTransfer.decode(text).get()
        XCTAssertEqual(decoded?.count, 1)
        XCTAssertEqual(decoded?.first?.name, "测试项目")
        XCTAssertNotEqual(decoded?.first?.id, p.id, "导入应生成新 ID")
        XCTAssertTrue(decoded?.first?.history.isEmpty ?? false)
        XCTAssertEqual(decoded?.first?.steps.count, 2)

        // 单个项目 JSON 也能导入
        let single = try ProjectFile.encoder.encode(p)
        let singleText = String(data: single, encoding: .utf8)!
        let one = try? ProjectTransfer.decode(singleText).get()
        XCTAssertEqual(one?.count, 1)

        // 不合法的 JSON
        if case .failure = ProjectTransfer.decode("not json") {
            // ok
        } else {
            XCTFail("非法 JSON 应导入失败")
        }

        // 旧版本缺字段的 JSON 也能容错解码
        let minimal = "{\"name\":\"旧项目\",\"steps\":[{\"url\":\"https://a.com\",\"rules\":{\"success\":[{\"path\":\"code\",\"op\":\"equals\",\"value\":\"1\"}]}}]}"
        let tolerant = try? ProjectTransfer.decode(minimal).get()
        XCTAssertEqual(tolerant?.first?.name, "旧项目")
        XCTAssertEqual(tolerant?.first?.steps.first?.method, "POST")
        XCTAssertEqual(tolerant?.first?.steps.first?.rules.messagePaths, ["message", "msg"])
    }

    // MARK: - cURL / 抓包一键导入

    func testCurlParserParsesTypicalCapture() {
        let curl = """
        curl 'https://api.example.com/api/checkin?token=abc123&from=mp' \\
          -H 'Host: api.example.com' \\
          -H 'content-type: application/json' \\
          -H 'Authorization: Bearer eyJhbGciOiJIUzI1NiJ9.eyJleHAiOjQxMDI0NDQ4MDB9.sig' \\
          --data-raw '{"taskId":7,"accessToken":"body-token","note":"hi"}' \\
          --compressed
        """
        let req = CurlParser.parse(curl)
        XCTAssertNotNil(req)
        XCTAssertEqual(req?.method, "POST")
        XCTAssertEqual(req?.url, "https://api.example.com/api/checkin?token=abc123&from=mp")
        XCTAssertEqual(req?.headers.first(where: { $0.key.lowercased() == "content-type" })?.value, "application/json")
        XCTAssertNil(req?.headers.first(where: { $0.key.lowercased() == "host" }))
        XCTAssertNil(req?.headers.first(where: { $0.key.lowercased() == "accept-encoding" }))
        XCTAssertTrue(req?.body.contains("\"taskId\":7") ?? false)

        // 导入后：URL 里的 token、Authorization 头、请求体里的 accessToken 都会被抽成变量
        let result = CurlImporter.analyze(curl)
        XCTAssertNotNil(result)
        let keys = result?.variables.map { $0.key } ?? []
        XCTAssertTrue(keys.contains("token"))
        XCTAssertTrue(keys.contains("authorization"))
        XCTAssertTrue(keys.contains("accesstoken"))
        XCTAssertEqual(result?.credentialVariable, "authorization")
        let step = result?.step
        XCTAssertTrue(step?.url.contains("token={{urlencode:token}}") ?? false)
        XCTAssertEqual(step?.headers.first(where: { $0.key == "Authorization" })?.value, "{{authorization}}")
        XCTAssertTrue(step?.body.contains("\"accessToken\":\"{{json:accesstoken}}\"") ?? false)
        XCTAssertEqual(result?.project.name, "example.com 签到")
        XCTAssertEqual(result?.project.allowInsecureTLS, false)
        XCTAssertEqual(result?.project.credential.variableName, "authorization")
        XCTAssertEqual(result?.project.credential.required, true)
        XCTAssertNotNil(result?.project.credential.expiresAt)

        // 默认规则：能识别已完成 / 凭证过期 / 正常成功
        let rules = step?.rules ?? StepRules()
        let already = RuleContext(json: nil, rawBody: "{\"msg\":\"您已经签到过了\"}", headers: [:], statusCode: 200)
        XCTAssertEqual(RuleEngine.classify(rules: rules, in: already, networkError: nil), .alreadyDone)
        let expired = RuleContext(json: nil, rawBody: "{\"msg\":\"token已过期\"}", headers: [:], statusCode: 200)
        XCTAssertEqual(RuleEngine.classify(rules: rules, in: expired, networkError: nil), .expired)
        let ok = RuleContext(json: nil, rawBody: "{\"msg\":\"签到成功\"}", headers: [:], statusCode: 200)
        XCTAssertEqual(RuleEngine.classify(rules: rules, in: ok, networkError: nil), .success)

        // 渲染后的请求应还原真实值
        let vars = Dictionary(uniqueKeysWithValues: (result?.variables ?? []).map { ($0.key, $0.value) })
        let renderedURL = TemplateEngine.render(step?.url ?? "", vars: vars)
        XCTAssertEqual(renderedURL, "https://api.example.com/api/checkin?token=abc123&from=mp")
    }

    func testRawHTTPAndFormImport() {
        let raw = """
        POST /user/checkin HTTP/1.1
        Host: app.example.cn
        Content-Type: application/x-www-form-urlencoded
        cookie: uid=1001; sid=abcdef
        Content-Length: 42

        uid=1001&sign=zzz999&action=checkin
        """
        let req = CurlParser.parse(raw)
        XCTAssertEqual(req?.method, "POST")
        XCTAssertEqual(req?.url, "https://app.example.cn/user/checkin")
        let result = CurlImporter.analyze(raw)
        let keys = result?.variables.map { $0.key } ?? []
        XCTAssertTrue(keys.contains("cookie"))
        XCTAssertTrue(keys.contains("sign"))
        XCTAssertEqual(result?.credentialVariable, "cookie")
        XCTAssertEqual(result?.step.body, "uid=1001&sign={{urlencode:sign}}&action=checkin")
        XCTAssertEqual(result?.step.headers.first(where: { $0.key.lowercased() == "cookie" })?.value, "{{cookie}}")
        XCTAssertNil(result?.step.headers.first(where: { $0.key.lowercased() == "content-length" }))

        // 只粘贴一条网址
        let bare = CurlParser.parse("https://m.example.com/task/sign?token=qqq")
        XCTAssertEqual(bare?.method, "GET")
        XCTAssertEqual(bare?.url, "https://m.example.com/task/sign?token=qqq")
        XCTAssertEqual(CurlImporter.analyze("https://m.example.com/task/sign?token=qqq")?.credentialVariable, "token")

        // 无法识别的内容
        XCTAssertNil(CurlParser.parse("你好，这是一段普通文字"))
    }

    func testCurlShellDetails() {
        let curl = "curl -sSL -X GET --url 'https://x.test/api/list' -b 'a=1; b=2' -H $'x-sign: ab\\x2fcd' -H 'accept: */*'"
        let req = CurlParser.parse(curl)
        XCTAssertEqual(req?.method, "GET")
        XCTAssertEqual(req?.url, "https://x.test/api/list")
        XCTAssertEqual(req?.headers.first(where: { $0.key == "Cookie" })?.value, "a=1; b=2")
        XCTAssertEqual(req?.headers.first(where: { $0.key.lowercased() == "x-sign" })?.value, "ab/cd")
        let result = CurlImporter.analyze(curl)
        XCTAssertEqual(result?.credentialVariable, "cookie")
        XCTAssertTrue(result?.variables.contains(where: { $0.key == "x_sign" }) ?? false)

        // 变量名清洗
        XCTAssertEqual(CurlImporter.sanitize("X-Access-Token"), "x_access_token")
        XCTAssertEqual(CurlImporter.sanitize("date"), "x_date")
        XCTAssertEqual(CurlImporter.sanitize("123abc"), "v_123abc")
        // 普通字段不应被误判为凭证
        XCTAssertFalse(CurlImporter.isTokenName("designId"))
        XCTAssertFalse(CurlImporter.isTokenName("uid"))
        XCTAssertTrue(CurlImporter.isTokenName("accessToken"))
        XCTAssertTrue(CurlImporter.isTokenName("X-Session-Id"))
    }

    // MARK: - 圈X 抓包记录整段复制 / 剪贴板识别

    func testMiningQuantumultXRecordText() {
        let dump = """
        POST https://api.demo.test/wx/checkin
        原始请求地址
        https://api.demo.test/wx/checkin?from=mp&inviteCode=AB12
        请求头
        Host: api.demo.test
        Authorization: Bearer eyJhbGciOiJIUzI1NiJ9.eyJleHAiOjQxMDI0NDQ4MDB9.sig
        Content-Type: application/json
        Accept-Encoding: br;q=1.0,gzip;q=0.9
        X-Client-Ver: 3.2.1
        请求体
        {"taskId":"t1","token":"body-token-123","remark":"每天"}
        响应头
        HTTP/1.1 200 OK
        Date: Wed, 06 Apr 2022 06:27:02 GMT
        Server: nginx
        Content-Type: application/json
        Set-Cookie: sid=response-cookie
        响应体
        {"code":0,"msg":"签到成功","data":{"url":"https://cdn.demo.test/a.png","token":"response-token"}}
        """
        let req = CurlParser.parse(dump)
        XCTAssertNotNil(req)
        XCTAssertEqual(req?.method, "POST")
        XCTAssertEqual(req?.url, "https://api.demo.test/wx/checkin?from=mp&inviteCode=AB12")
        XCTAssertEqual(req?.headers.first(where: { $0.key == "Authorization" })?.value, "Bearer eyJhbGciOiJIUzI1NiJ9.eyJleHAiOjQxMDI0NDQ4MDB9.sig")
        XCTAssertNotNil(req?.headers.first(where: { $0.key == "X-Client-Ver" }))
        XCTAssertNil(req?.headers.first(where: { $0.key.lowercased() == "host" }))
        XCTAssertNil(req?.headers.first(where: { $0.key.lowercased() == "accept-encoding" }))
        XCTAssertNil(req?.headers.first(where: { $0.key.lowercased() == "server" }))
        XCTAssertNil(req?.headers.first(where: { $0.key.lowercased() == "set-cookie" }))
        XCTAssertNil(req?.headers.first(where: { $0.key.lowercased() == "date" }))
        XCTAssertEqual(req?.body, "{\"taskId\":\"t1\",\"token\":\"body-token-123\",\"remark\":\"每天\"}")

        // 变量识别：只认请求部分的凭证，响应体 / 响应头里的不能混进来
        let result = CurlImporter.analyze(dump)
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.credentialVariable, "authorization")
        let keys = result?.variables.map { $0.key } ?? []
        XCTAssertTrue(keys.contains("authorization"))
        XCTAssertTrue(keys.contains("token"))
        XCTAssertTrue(result?.step.url.hasPrefix("https://api.demo.test/wx/checkin?from=mp") ?? false)
        XCTAssertEqual(result?.step.headers.first(where: { $0.key == "Authorization" })?.value, "{{authorization}}")
        XCTAssertFalse(result?.variables.contains(where: { $0.value == "response-token" || $0.value == "response-cookie" }) ?? true)
        XCTAssertEqual(CurlImporter.host(of: result?.step.url ?? ""), "api.demo.test")
        XCTAssertEqual(result?.project.name, "demo.test 签到")
    }

    func testMiningUrlFirstRecordAndLooseText() {
        // 圈X 记录详情：第一行是网址，下面跟着请求头 / 请求体
        let dump = """
        https://api.demo.test/user/info?token=pre
        请求头
        token: abc.def.ghi
        请求体
        无
        响应头
        HTTP/1.1 200 OK
        响应体
        {"code":0,"msg":"ok"}
        """
        let req = CurlParser.parse(dump)
        XCTAssertEqual(req?.method, "GET")
        XCTAssertEqual(req?.url, "https://api.demo.test/user/info?token=pre")
        XCTAssertEqual(req?.body, "")
        XCTAssertEqual(req?.headers.first(where: { $0.key == "token" })?.value, "abc.def.ghi")
        XCTAssertNil(req?.headers.first(where: { $0.key.lowercased() == "content-type" }))

        // 任意聊天文字里夹着一条网址也能认出来
        let chat = """
        在微信里点了签到，帮忙看看：
        页面 https://h5.demo.test/checkin?token=abc123&from=wx 已打开
        """
        let loose = CurlParser.parse(chat)
        XCTAssertEqual(loose?.method, "GET")
        XCTAssertEqual(loose?.url, "https://h5.demo.test/checkin?token=abc123&from=wx")
        XCTAssertEqual(CurlImporter.analyze(chat)?.credentialVariable, "token")

        // 没有网址的普通文字仍然不识别
        XCTAssertNil(CurlParser.parse("今天天气不错\n明天也是"))
        XCTAssertEqual(CurlImporter.host(of: "https://user:pass@Api.Demo.test:8443/a/b?x=1"), "api.demo.test")
    }

    func testMergeCapturedUpdatesCredential() {
        var project = CheckinProject()
        project.name = "测试"
        project.steps = [ActionStep(kind: .http, name: "签到", method: "POST", url: "https://api.demo.test/checkin")]
        project.variables = [
            Variable(key: "authorization", value: "Bearer old", note: "请求头"),
            Variable(key: "keep", value: "v")
        ]
        project.credential = CredentialState(variableName: "authorization", required: true, capturedAt: nil, expiresAt: nil, expiredFlag: true, lastReason: "登录已过期")
        let now = Date(timeIntervalSince1970: 100)
        let jwt = "eyJhbGciOiJIUzI1NiJ9.eyJleHAiOjE3MDAwMDAwMDB9.sig"
        project.mergeCaptured([
            Variable(key: "authorization", value: "Bearer " + jwt, note: "请求头"),
            Variable(key: "newkey", value: "n")
        ], credentialKey: "authorization", now: now)
        XCTAssertEqual(project.variables.first(where: { $0.key == "authorization" })?.value, "Bearer " + jwt)
        XCTAssertEqual(project.variables.first(where: { $0.key == "keep" })?.value, "v")
        XCTAssertEqual(project.variables.first(where: { $0.key == "newkey" })?.value, "n")
        XCTAssertEqual(project.variables.count, 3)
        XCTAssertFalse(project.credential.expiredFlag)
        XCTAssertEqual(project.credential.lastReason, "")
        XCTAssertEqual(project.credential.required, true)
        XCTAssertEqual(project.credential.capturedAt, now)
        XCTAssertEqual(project.credential.expiresAt, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(project.steps.count, 1)
    }
}
