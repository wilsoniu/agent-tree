import Foundation

/// An offline check of local preferences, not a probe of live runtime permissions.
struct SetupCheck: Equatable {
    var limit: Int? = nil
    var enabled: Bool? = nil
    var legacy = false
    var conflict = false
    var configProblem: String? = nil
    var instructionFile = "AGENTS.md"
    var instructionProblem: String? = nil
    var guidance = false
    var nested = false

    var configReady: Bool { !conflict && configProblem == nil && enabled != false && (limit ?? 0) > 0 }
    var ready: Bool { configReady && guidance && nested }

    static func read(home: URL) -> SetupCheck {
        var result = SetupCheck()
        do {
            let config = try String(contentsOf: home.appendingPathComponent("config.toml"), encoding: .utf8)
            result.inspectConfig(config)
        } catch {
            result.configProblem = missing(error) ? "未找到 config.toml" : "无法读取 config.toml"
        }
        for name in ["AGENTS.override.md", "AGENTS.md"] {
            result.instructionFile = name
            do {
                let text = try String(contentsOf: home.appendingPathComponent(name), encoding: .utf8)
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    if name == "AGENTS.override.md" { continue }
                    result.instructionProblem = "AGENTS.md 为空"
                    break
                }
                result.inspectInstructions(text)
                break
            } catch {
                if missing(error) && name == "AGENTS.override.md" { continue }
                result.instructionProblem = missing(error) ? "未找到 " + name : "无法读取 " + name
                break
            }
        }
        return result
    }

    private static func missing(_ error: Error) -> Bool {
        let e = error as NSError
        return e.domain == NSCocoaErrorDomain && [NSFileReadNoSuchFileError, NSFileNoSuchFileError].contains(e.code)
    }

    // Keep quoted dots and comment markers intact. Only simple keys, not
    // arbitrary TOML expressions, can identify an agents setting here.
    private static func split(_ string: String, on separator: Character) -> [String] {
        var parts = [String]()
        var value = ""
        var quote: Character?
        var escaped = false
        for char in string {
            if escaped { escaped = false }
            else if let q = quote {
                if char == q { quote = nil }
                else if char == "\\" && q == "\"" { escaped = true }
            } else if char == "'" || char == "\"" { quote = char }
            else if char == separator {
                parts.append(value.trimmingCharacters(in: .whitespaces))
                if separator == "#" { return parts }
                value = ""
                continue
            }
            value.append(char)
        }
        parts.append(value.trimmingCharacters(in: .whitespaces))
        return parts
    }

    private static func keys(_ line: String) -> [String] {
        split(line, on: ".").map { key in
            guard key.count >= 2, let first = key.first, first == key.last, first == "'" || first == "\"" else { return key }
            return String(key.dropFirst().dropLast())
        }
    }

    private mutating func inspectConfig(_ text: String) {
        let canonical = "max_concurrent_threads_per_session"
        var table = [String]()
        var declared = false
        var dotted = false
        var seen = Set<String>()
        enabled = true
        for line in text.split(whereSeparator: { $0.isNewline }) {
            let raw = Self.split(String(line), on: "#")[0]
            if raw.isEmpty { continue }
            if raw.contains("\"\"\"") || raw.contains("'''") {
                configProblem = "配置含多行字符串，请核对并发设置"
                return
            }
            if raw.first == "[" {
                if raw.last != "]" { table = ["?"]; continue }
                let array = raw.hasPrefix("[[") && raw.hasSuffix("]]")
                let count = array ? 2 : 1
                table = Self.keys(String(raw.dropFirst(count).dropLast(count)))
                if table == ["agents"] {
                    if array { configProblem = "请使用普通 [agents] 配置表"; return }
                    if declared || dotted { conflict = true }
                    declared = true
                }
                continue
            }
            guard table.isEmpty || table == ["agents"] else { continue }
            let pair = Self.split(raw, on: "=")
            let path = table + Self.keys(pair[0])
            guard path.first == "agents" else { continue }
            if path.count == 1 { configProblem = "请核对 agents 内联配置"; return }
            guard path.count == 2 && [canonical, "max_threads", "enabled"].contains(path[1]) else { continue }
            if table.isEmpty { dotted = true }
            let key = path[1]
            guard pair.count == 2 else { configProblem = "请核对 [agents] 中的设置"; return }
            let value = pair[1]
            if !seen.insert(key).inserted { conflict = true }
            if key == "enabled" {
                enabled = Bool(value)
                if enabled == nil { configProblem = "enabled 应为 true 或 false" }
            } else {
                if key == "max_threads" { legacy = true }
                if seen.contains(canonical) && legacy { conflict = true }
                if value.range(of: #"^\+?[1-9](?:_?[0-9])*$"#, options: .regularExpression) != nil,
                   let parsed = Int(value.replacingOccurrences(of: "_", with: "")) {
                    limit = parsed
                } else {
                    configProblem = "并发上限应为正整数"
                }
            }
        }
        if conflict { configProblem = "存在重复或混用的并发设置"; limit = nil }
        else if configProblem != nil { return }
        else if enabled == false { configProblem = "子 Agent 已停用" }
        else if limit == nil { configProblem = "未设置子 Agent 并发上限" }
    }

    private mutating func inspectInstructions(_ markdown: String) {
        let plain = markdown.lowercased().replacingOccurrences(of: #"(?s)<!--.*?(?:-->|$)"#, with: " ", options: .regularExpression)
        var fence: Character?
        var agent = false, proactive = false, parallel = false
        for row in plain.components(separatedBy: .newlines) {
            let text = row.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("```") || text.hasPrefix("~~~") {
                if fence == nil { fence = text.first }
                else if fence == text.first { fence = nil }
                continue
            }
            guard fence == nil, !row.hasPrefix("    "), !row.hasPrefix("\t"),
                  !text.hasPrefix("#"), !text.hasPrefix("//"), !text.hasPrefix(">") else { continue }
            let line = text.replacingOccurrences(of: #"[\x60*]"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\.\s+"#, with: "。", options: .regularExpression)
            for fragment in line.components(separatedBy: CharacterSet(charactersIn: "。；;!?！？")) {
                let s = fragment.replacingOccurrences(of: #"[\s_-]+"#, with: "", options: .regularExpression)
                guard !s.isEmpty else { continue }
                func has(_ words: String...) -> Bool { words.contains(where: s.contains) }
                if has("不要","不应","禁止","禁用","不能","不得","不允许","关闭","无需启用","不可","严禁","donot","don't","never","disable","mustnot","shouldnot","forbid","avoidusing","don’t","notallowed","nochild","nonested") { continue }
                let mentions = has("subagent","子agent","子智能体","子代理","子助手","子任务代理","childagent")
                let action = has("主动","积极","自动","尽早","默认","proactiv","automatical","bydefault","immediately","withoutwaiting")
                let concurrency = has("并行","并发","同时","parallel","concurren","simultaneous")
                agent = agent || mentions
                proactive = proactive || action
                parallel = parallel || concurrency
                let recursive = has("嵌套","逐级","层层","各级","下级","每一层","子级","二级","再派","再次","进一步","继续","向下","自己的","nested","recursiv","everylevel","theirown","further","anotherlevel","subsubagent")
                let delegates = has("调用","创建","派","委托","分工","分配","拆分","启动","spawn","launch","delegate","delegation","assign","create","split")
                // Two mentions can both be recipients. Require the first agent to
                // perform the delegation unless the text explicitly names a level.
                let subagentDelegates = s.range(
                    of: #"(?:subagents?|子agent|子代理|子智能体)(?:can|may|should|must|will|to|应当|应该|可以|可|应|也|能)?(?:also|proactively|automatically|主动|自动|再|也)?(?:spawn|launch|delegate|assign|create|调用|创建|派|分配|委托|启动).*?(?:subagents?|子agent|子代理|子智能体)"#,
                    options: .regularExpression
                ) != nil
                nested = nested || (delegates && (recursive || subagentDelegates) && (mentions || has("delegation","下级","二级","嵌套","每一层")))
            }
        }
        guidance = agent && proactive && parallel
        if !guidance { instructionProblem = "未确认子 Agent 主动并行分工的指令" }
        else if !nested { instructionProblem = "未确认子 Agent 继续分工的指令" }
    }
}
