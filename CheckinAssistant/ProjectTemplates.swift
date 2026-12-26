import Foundation

struct ProjectTemplate: Identifiable {
    let id = UUID()
    let name: String
    let emoji: String
    let subtitle: String
    /// 需要用户填写的内容提示
    let requirement: String
    let make: () -> CheckinProject
}

/// 内置模板：三个来自你提供的圈X脚本的等价配置 + 通用网页 Cookie 签到 + 空白 JS / 空白项目
enum ProjectTemplates {
    private static func kv(_ pairs: [(String, String)]) -> [KeyValue] {
        pairs.map { KeyValue(key: $0.0, value: $0.1) }
    }

    static var all: [ProjectTemplate] {
        [shiyou, jichang, fanzan, genericCookie, blankScript, blank]
    }

    // MARK: - 1. 石油：签到 + 查询任务列表 + 循环完成未完成任务

    static var shiyou: ProjectTemplate {
        let commonHeaders = kv([
            ("content-type", "application/json"),
            ("Referer", "https://servicewechat.com/wx29f98f5cb0e9c9cb/158/page-frame.html"),
            ("User-Agent", "Mozilla/5.0 (iPhone; CPU iPhone OS 15_3_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 MicroMessenger/8.0.78(0x18004e33) NetType/4G Language/zh_CN"),
            ("authorization", "BEARER {{token}}"),
            ("x-sys", "shandong")
        ])

        let signBody = "{\"eventCode\":\"CONSECUTIVE_SIGN_IN\",\"eventSourceCode\":\"WECHAT_MINI_PROGRAM\",\"memberName\":\"{{memberName}}\",\"memberId\":\"{{memberId}}\",\"mobilePhone\":\"{{mobilePhone}}\",\"unionId\":\"{{unionId}}\"}"
        let signRules = StepRules(
            success: [Condition(path: "code", op: .equals, value: "1")],
            alreadyDone: [Condition(path: "code", op: .equals, value: "0")],
            messagePaths: ["message", "msg"],
            successTemplate: "✅ 签到成功！连续{{res.data.consecutiveDays}}天 +{{res.data.pointsValue}}豆",
            alreadyTemplate: "今日已签到{{res.message|}}"
        )
        let step1 = ActionStep(
            kind: .http, name: "每日签到", method: "POST",
            url: "https://points-shandong.sprucesmart.com/points/api/obtainPoints",
            headers: commonHeaders, body: signBody, delayAfterMs: 800, rules: signRules
        )

        let queryRules = StepRules(
            success: [Condition(path: "code", op: .equals, value: "1")],
            messagePaths: ["message", "msg"],
            successTemplate: "已获取任务列表",
            headline: false
        )
        var step2 = ActionStep(
            kind: .http, name: "查询每日任务", method: "GET",
            url: "https://points-shandong.sprucesmart.com/points/rule/queryDailyTask?memberId={{memberId}}",
            headers: commonHeaders, delayAfterMs: 800, rules: queryRules
        )
        step2.continueOnFailure = true

        let taskBody = "{\"eventCode\":\"{{item.eventCode}}\",\"eventSourceCode\":\"WECHAT_MINI_PROGRAM\",\"memberId\":\"{{memberId}}\",\"memberName\":\"{{memberName}}\",\"mobilePhone\":\"{{mobilePhone}}\",\"unionId\":\"{{unionId}}\",\"memberCode\":\"{{memberCode}}\",\"promotionLink\":\"{{item.promotionLink|/}}\"}"
        let taskRules = StepRules(
            success: [Condition(path: "code", op: .equals, value: "1")],
            alreadyDone: [Condition(path: "code", op: .equals, value: "0")],
            messagePaths: ["message", "msg"],
            successTemplate: "✅ {{item.taskName}} 完成！+{{item.pointsValue}}豆",
            alreadyTemplate: "{{item.taskName}} 已完成{{res.message|}}"
        )
        let taskCall = ActionStep(
            kind: .http, name: "执行任务", method: "POST",
            url: "https://points-shandong.sprucesmart.com/points/api/obtainPoints",
            headers: commonHeaders, body: taskBody, delayAfterMs: 800, rules: taskRules
        )

        var loop = ActionStep(kind: .forEach, name: "自动完成每日任务")
        loop.arrayPath = "data"
        loop.filterPath = "finishedStatus"
        loop.filterValue = "2"
        loop.itemKey = "item"
        loop.maxCount = 30
        loop.children = [taskCall]

        return ProjectTemplate(
            name: "石油一键签到 + 动态任务",
            emoji: "🛢️",
            subtitle: "签到 → 查询每日任务 → 自动循环完成所有未完成任务（对应 1270349A2BE9.js）",
            requirement: "需要填写变量：token（JWT）、memberId、memberName、mobilePhone、memberCode、unionId",
            make: {
                var p = CheckinProject()
                p.name = "石油签到"
                p.emoji = "🛢️"
                p.notes = "对应圈X脚本：签到 → 查询任务列表 → 自动完成未完成任务。token 是 JWT，保存后会自动识别过期时间（到期前 24 小时提醒）。"
                p.variables = [
                    Variable(key: "token", value: "", note: "authorization 里的 JWT，不含 BEARER 前缀"),
                    Variable(key: "memberId", value: "", note: "memberId"),
                    Variable(key: "memberName", value: "", note: "memberName（脱敏手机号）"),
                    Variable(key: "mobilePhone", value: "", note: "mobilePhone"),
                    Variable(key: "memberCode", value: "", note: "memberCode"),
                    Variable(key: "unionId", value: "", note: "unionId")
                ]
                p.credential = CredentialState(variableName: "token", required: true)
                p.schedule = Schedule(enabled: true, hour: 8, minute: 5)
                p.steps = [step1, step2, loop]
                return p
            }
        )
    }

    // MARK: - 2. 机场：登录接口拿 Cookie → 带着 Cookie 签到

    static var jichang: ProjectTemplate {
        let loginRules = StepRules(
            success: [Condition(path: "$status", op: .equals, value: "200")],
            messagePaths: ["msg", "message"],
            successTemplate: "登录成功，已自动捕获 Cookie",
            failureTemplate: "",
            headline: false
        )
        let login = ActionStep(
            kind: .http, name: "登录获取 Cookie", method: "POST", url: "{{loginURL}}",
            headers: kv([
                ("Content-Type", "application/x-www-form-urlencoded"),
                ("Cookie", "_ga=GA1.2.913470031.1739372254; lang=zh-cn")
            ]),
            body: "email={{urlencode:email}}&passwd={{urlencode:passwd}}&rhhs=",
            delayAfterMs: 500, captureCookies: true, cookieVariable: "cookie",
            rules: loginRules
        )
        let checkinRules = StepRules(
            success: [Condition(path: "ret", op: .equals, value: "1")],
            alreadyDone: [
                Condition(path: "ret", op: .equals, value: "0"),
                Condition(path: "$raw", op: .regex, value: "已.*签到|签到过|已经")
            ],
            expired: [
                Condition(path: "ret", op: .equals, value: "0"),
                Condition(path: "$raw", op: .regex, value: "登录|过期|失效")
            ],
            messagePaths: ["msg", "message"],
            successTemplate: "{{res.msg|签到成功}}",
            alreadyTemplate: "{{res.msg|今日已完成}}"
        )
        let checkin = ActionStep(
            kind: .http, name: "每日签到", method: "POST", url: "{{checkinURL}}",
            headers: kv([
                ("Cookie", "{{cookie}}"),
                ("Content-Type", "application/x-www-form-urlencoded")
            ]),
            body: "", rules: checkinRules
        )

        return ProjectTemplate(
            name: "机场签到（登录自动取 Cookie）",
            emoji: "✈️",
            subtitle: "先调登录接口从 Set-Cookie 自动捕获 Cookie，再携带 {{cookie}} 调签到接口（对应 3A1018B582E8.js）",
            requirement: "需要填写变量：loginURL、checkinURL（换成你的机场地址）、email、passwd",
            make: {
                var p = CheckinProject()
                p.name = "机场签到"
                p.emoji = "✈️"
                p.notes = "两步：登录接口的 Set-Cookie 自动保存为变量 cookie → 签到接口通过 {{cookie}} 携带。模板里是占位地址，请改成你的机场真实地址。"
                p.allowInsecureTLS = true
                p.variables = [
                    Variable(key: "loginURL", value: "https://43.129.78.33:3300/auth/login", note: "登录接口地址"),
                    Variable(key: "checkinURL", value: "https://43.129.78.33:3300/user/checkin", note: "签到接口地址"),
                    Variable(key: "email", value: "", note: "登录邮箱"),
                    Variable(key: "passwd", value: "", note: "登录密码")
                ]
                p.credential = CredentialState(variableName: "cookie", required: false)
                p.schedule = Schedule(enabled: true, hour: 7, minute: 30)
                p.steps = [login, checkin]
                return p
            }
        )
    }

    // MARK: - 3. 51返赞：静态 token + 相同请求头，依次调两个签到接口

    static var fanzan: ProjectTemplate {
        let signHeaders = kv([
            ("appid", "10001"),
            ("version", "20240310"),
            ("timestamp", "{{timestamp}}"),
            ("platform", "2"),
            ("x-platform", "1"),
            ("Content-Type", "application/json"),
            ("x-sign", "{{xSign}}"),
            ("User-Agent", "StoreProduct/1 CFNetwork/1329 Darwin/21.3.0"),
            ("Accept", "*/*"),
            ("token", "{{token}}")
        ])
        let body = "{\"appid\":\"10001\",\"version\":\"20240310\"}"
        let rules = StepRules(
            success: [Condition(path: "message", op: .regex, value: "成功|已领取|已签到|获得")],
            alreadyDone: [Condition(path: "message", op: .regex, value: "已经|已签|重复|明天")],
            expired: [Condition(path: "message", op: .regex, value: "登录|过期|失效|重新登录|token")],
            messagePaths: ["message", "msg"],
            successTemplate: "{{res.message}}",
            alreadyTemplate: "{{res.message}}"
        )
        let step1 = ActionStep(
            kind: .http, name: "积分签到", method: "POST",
            url: "https://api.51fanzan.com/integral/signin",
            headers: signHeaders, body: body, delayAfterMs: 300, rules: rules
        )
        let step2 = ActionStep(
            kind: .http, name: "金币签到", method: "POST",
            url: "https://api.51fanzan.com/golds/sign/daily",
            headers: signHeaders, body: body, rules: rules
        )

        return ProjectTemplate(
            name: "51返赞签到（静态 Token）",
            emoji: "💰",
            subtitle: "同一组请求头 + Token，依次调用积分签到与金币签到（对应 51fanzanQD2.js）",
            requirement: "需要填写变量：token（即脚本里 $prefs 的 pdx_fz_token）",
            make: {
                var p = CheckinProject()
                p.name = "51返赞签到"
                p.emoji = "💰"
                p.notes = "积分签到 + 金币签到。返回的 message 如果带 \\u 转义会自动还原成中文；提示包含“登录 / 过期 / 失效”时会自动标记 Token 失效并提醒。"
                p.variables = [
                    Variable(key: "token", value: "", note: "抓包得到的 token（脚本里的 pdx_fz_token）"),
                    Variable(key: "xSign", value: "+dI0FqQWUNPpprrgTlwYSN7l4xqm6HOUNNcFaktFUWN2Xp5RAd9Oz0iFebRL+QskWP2ZSqHrZ1dep9L5HiVZDpypIYaf51ZyWM1DQTOJ1Lq2//3hyBegrdSBoaygF9uzDa8mUd1YBY/Uj64QF1J57u9tHBmiEUpI6knVfdm4OcVxn+A6DINOT/wdBdkuOEBB", note: "x-sign（来自原脚本，接口升级后可能需要更新）")
                ]
                p.credential = CredentialState(variableName: "token", required: true)
                p.schedule = Schedule(enabled: true, hour: 8, minute: 10)
                p.steps = [step1, step2]
                return p
            }
        )
    }

    // MARK: - 4. 通用：网页登录取 Cookie + 每日携带 Cookie 签到

    static var genericCookie: ProjectTemplate {
        let rules = StepRules(
            success: [Condition(path: "$status", op: .equals, value: "200")],
            expired: [Condition(path: "$status", op: .equals, value: "401")],
            messagePaths: ["message", "msg", "msg"],
            successTemplate: "签到请求成功（HTTP {{res.status}}）",
            alreadyTemplate: "今日已完成{{res.message|}}",
            failureTemplate: ""
        )
        let step = ActionStep(
            kind: .http, name: "携带 Cookie 签到", method: "POST", url: "{{checkinURL}}",
            headers: kv([
                ("Cookie", "{{cookie}}"),
                ("Content-Type", "application/json")
            ]),
            body: "{}", rules: rules
        )
        return ProjectTemplate(
            name: "通用网页 Cookie 签到",
            emoji: "🍪",
            subtitle: "打开网页登录后自动抓取 Cookie 并保存；每天带着 Cookie 调签到接口，Cookie 失效会提前/到点提醒",
            requirement: "需要设置：网页登录地址、checkinURL、Cookie 名（自动保存用）、签到判定条件",
            make: {
                var p = CheckinProject()
                p.name = "网页 Cookie 签到"
                p.emoji = "🍪"
                p.notes = "在「凭证与 Cookie → 网页取 Cookie 设置」里填入登录网页地址；登录后点「打开网页获取 cookie」，自动抓取全部 Cookie（含 HttpOnly）。之后按需修改签到接口和判定条件。"
                p.variables = [
                    Variable(key: "cookie", value: "", note: "网页登录后自动获取的 Cookie"),
                    Variable(key: "checkinURL", value: "https://example.com/api/checkin", note: "签到接口地址，改成你的")
                ]
                p.credential = CredentialState(variableName: "cookie", required: true)
                p.webCapture = WebCaptureConfig(enabled: true, url: "https://example.com/login", variableName: "cookie", autoCookieNames: [], domainFilter: "")
                p.schedule = Schedule(enabled: true, hour: 8, minute: 0)
                p.steps = [step]
                return p
            }
        )
    }

    // MARK: - 5. 空白 JS 脚本（圈X 兼容）

    static var blankScript: ProjectTemplate {
        let sample = """
        // 圈X 兼容脚本示例：支持 $task.fetch / $notify / $prefs / $done / setTimeout / console.log
        const url = 'https://example.com/api/checkin';
        const cookie = $prefs.valueForKey('cookie');
        $task.fetch({
          url: url,
          method: 'POST',
          headers: { 'Content-Type': 'application/json', 'Cookie': cookie },
          body: JSON.stringify({})
        }).then(res => {
          console.log('status=' + res.statusCode + ' body=' + res.body);
          let j = {};
          try { j = JSON.parse(res.body); } catch (e) {}
          if (j.code === 1) {
            $notify('示例签到', '✅ 签到成功', j.message || res.body);
          } else if (j.code === 0) {
            $notify('示例签到', '☑️ 今日已完成', j.message || '');
          } else {
            $notify('示例签到', '❌ 签到失败', j.message || res.body);
          }
          $done();
        }).catch(err => {
          $notify('示例签到', '❌ 请求失败', String(err && err.error || err));
          $done();
        });
        """
        return ProjectTemplate(
            name: "空白 JS 脚本（圈X 兼容）",
            emoji: "🧩",
            subtitle: "把现有的圈X签到脚本整段粘贴进来即可运行；变量表就是 $prefs 的存储",
            requirement: "粘贴脚本，并在变量表填好脚本需要的 $prefs 项（如 cookie / token）",
            make: {
                var p = CheckinProject()
                p.name = "JS 签到脚本"
                p.emoji = "🧩"
                p.engine = .script
                p.script = sample
                p.notes = "支持 $task.fetch、$notify、$prefs.valueForKey / setValueForKey、$done、setTimeout、clearTimeout、console.log。"
                p.variables = [
                    Variable(key: "cookie", value: "", note: "脚本里 $prefs.valueForKey('cookie') 读取的值")
                ]
                p.credential = CredentialState(variableName: "cookie", required: true)
                p.schedule = Schedule(enabled: false, hour: 8, minute: 0)
                return p
            }
        )
    }

    // MARK: - 6. 空白项目

    static var blank: ProjectTemplate {
        ProjectTemplate(
            name: "空白项目",
            emoji: "📝",
            subtitle: "从零开始配置一个签到项目：添加变量、HTTP 步骤、判定条件和定时",
            requirement: "",
            make: {
                var p = CheckinProject()
                p.name = "新签到项目"
                p.emoji = "📅"
                p.notes = ""
                p.steps = [ActionStep(kind: .http, name: "步骤 1", method: "GET", url: "https://example.com/", rules: StepRules(expired: [], messagePaths: ["message", "msg"], failureTemplate: ""))]
                p.schedule = Schedule(enabled: false, hour: 8, minute: 0)
                return p
            }
        )
    }
}
