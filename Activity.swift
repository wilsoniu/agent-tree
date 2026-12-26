import Foundation
import SQLite3

/// Project only public timeline fields. No reasoning records, diffs, raw tool results or
/// command lines go over the bridge. Both queries use (thread_id,turn_id,rollout_ordinal).
final class ActivityReader {
    // One instance per serial SQLite connection. Always reset statements after
    // use, including early-return paths, so no WAL snapshot survives a query.
    private let db: OpaquePointer
    private var statements: [String: OpaquePointer] = [:]

    init(db: OpaquePointer) { self.db = db }
    deinit { for statement in statements.values { sqlite3_finalize(statement) } }

    private struct Event {
        var time: Int64
        var kind: String
        var text: String
        var value: [String:Any] { ["time": time, "kind": kind, "text": text] }
    }

    private static let recent = """
        SELECT item_type, created_at_ms,
          CASE WHEN length(CAST(item_json AS BLOB)) > 524288 THEN NULL
          WHEN json_valid(item_json) THEN
            CASE item_type
              WHEN 'commandExecution' THEN json_array(
                  json_extract(item_json,'$.status'),
                  json_extract(item_json,'$.commandActions[0].type'),
                  json_extract(item_json,'$.commandActions[0].path'),
                  substr(coalesce(json_extract(item_json,'$.commandActions[0].command'),
                                  json_extract(item_json,'$.command')),1,160))
              WHEN 'fileChange' THEN json_array(json_extract(item_json,'$.status'),
                  json_extract(item_json,'$.changes[0].kind.type'),
                  json_extract(item_json,'$.changes[0].path'),json_array_length(item_json,'$.changes'))
              WHEN 'subAgentActivity' THEN json_extract(item_json,'$.kind','$.agentPath')
              WHEN 'mcpToolCall' THEN json_extract(item_json,'$.status','$.server','$.tool')
              WHEN 'agentMessage' THEN substr(json_extract(item_json,'$.text'),1,1800)
              WHEN 'userMessage' THEN substr(json_extract(item_json,'$.content[0].text'),1,1800)
              WHEN 'imageView' THEN json_array(json_extract(item_json,'$.path'))
              WHEN 'webSearch' THEN json_array(substr(json_extract(item_json,'$.query'),1,120))
              WHEN 'sleep' THEN json_array(json_extract(item_json,'$.durationMs'))
            END
          END
        FROM thread_items
        WHERE thread_id=? AND turn_id=? AND item_type IN
        ('agentMessage','userMessage','fileChange','commandExecution','mcpToolCall','subAgentActivity',
         'imageView','imageGeneration','webSearch','sleep','contextCompaction')
        ORDER BY rollout_ordinal DESC LIMIT 12
        """
    private static let introduction = """
        SELECT CASE WHEN length(CAST(item_json AS BLOB)) <= 262144 AND json_valid(item_json) THEN
        CASE item_type
          WHEN 'userMessage' THEN coalesce(
            (SELECT substr(json_extract(value,'$.text'),1,2800) FROM json_each(item_json,'$.content')
             WHERE json_extract(value,'$.type')='text' LIMIT 1),'')
          WHEN 'agentMessage' THEN substr(json_extract(item_json,'$.text'),1,1800)
        END END
        FROM thread_items WHERE thread_id=? AND turn_id=? AND item_type IN ('userMessage','agentMessage')
        ORDER BY rollout_ordinal ASC LIMIT 3
        """

    func read(threadID: String, turnID: String?,
                     firstMessage: String, path: String) -> [String:Any] {
        var events = [Event]()
        var task = ""
        if let turn = turnID, !turn.isEmpty {
            query(Self.introduction, threadID, turn) { row in
                guard let value = sqlite3_column_text(row, 0) else { return true }
                task = Self.clean(String(cString: value), limit: 200)
                return task.isEmpty
            }
            query(Self.recent, threadID, turn) { row in
                guard let source = sqlite3_column_text(row, 0) else { return true }
                let type = String(cString: source)
                let time = sqlite3_column_int64(row, 1)
                if type == "agentMessage" || type == "userMessage" {
                    if let string = sqlite3_column_text(row, 2) {
                        let text = Self.clean(String(cString: string))
                        if !text.isEmpty {
                            events.append(Event(time: time, kind: type == "userMessage" ? "user" : "message", text: text))
                        }
                    }
                    return events.count < 8
                }
                var fields = [String]()
                if let raw = sqlite3_column_blob(row, 2) {
                    let data = Data(bytes: raw, count: Int(sqlite3_column_bytes(row, 2)))
                    let values = (try? JSONSerialization.jsonObject(with: data)) as? [Any] ?? []
                    fields = values.map { ($0 as? String) ?? ($0 as? NSNumber)?.stringValue ?? "" }
                }
                fields += ["","","",""]
                let (kind, text) = Self.describe(type, fields)
                if !text.isEmpty { events.append(Event(time:time, kind:kind, text:text)) }
                return events.count < 8
            }
        }
        if task.isEmpty { task = Self.clean(firstMessage, limit: 200) }
        if task.isEmpty || ["OK","DONE","完成","已完成"].contains(task.uppercased()) {
            if let file = events.first(where: { $0.kind == "file" }) { task = file.text }
            else if let name = path.split(separator: "/").last, name != "root" {
                task = Self.clean(String(name).replacingOccurrences(of: "_", with: " "), limit: 100)
            }
        }
        return ["task": task, "activity": events.first?.text ?? "", "events": events.map { $0.value }]
    }

    private func query(_ sql: String, _ thread: String, _ turn: String, process: (OpaquePointer) -> Bool) {
        let statement: OpaquePointer
        if let prepared = statements[sql] {
            statement = prepared
        } else {
            var s: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK, let ptr = s else { return }
            statement = ptr
            statements[sql] = ptr
        }
        defer { sqlite3_reset(statement); sqlite3_clear_bindings(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(statement, 1, thread, -1, transient)
        sqlite3_bind_text(statement, 2, turn, -1, transient)
        while sqlite3_step(statement) == SQLITE_ROW {
            if !process(statement) { break }
        }
    }

    private static func describe(_ type: String, _ f: [String]) -> (String,String) {
        func labeled(_ label: String, _ name: String) -> String {
            name.isEmpty ? label : label + " " + name
        }
        func status(_ text: String) -> String {
            switch f[0] {
            case "failed": return text + tr(" · Failed", " · 失败")
            case "declined": return text + tr(" · Declined", " · 已拒绝")
            case "inProgress","running": return tr(text + " · Running", "正在" + text)
            case "cancelled","canceled","interrupted": return text + tr(" · Stopped", " · 已停止")
            default: return text
            }
        }
        switch type {
        case "commandExecution":
            let name = basename(f[2])
            switch f[1] {
            case "read": return ("tool", status(labeled(tr("Read", "读取"), name)))
            case "search": return ("search", status(labeled(tr("Search", "搜索"), name)))
            case "listFiles": return ("tool", status(labeled(tr("List files", "查看目录"), name)))
            default: return ("tool", status(command(f[3])))
            }
        case "fileChange":
            let op: String
            switch f[1] {
            case "add": op = tr("Add", "新增")
            case "delete": op = tr("Delete", "删除")
            case "update": op = tr("Edit", "修改")
            default: op = tr("Change file", "更改文件")
            }
            let count = Int(f[3]) ?? 0
            let suffix = count > 1 ? tr(" (\(count) files)", " 等 \(count) 个文件") : ""
            return ("file", status(labeled(op, basename(f[2])) + suffix))
        case "subAgentActivity":
            let name = f[1] == "/root" ? tr("Main agent", "主 Agent") : basename(f[1])
            let label: String
            switch f[0] {
            case "started": label = tr("Assigned to", "派发给")
            case "completed": label = tr("Result from", "收到结果")
            case "interacted": label = tr("Contacted", "沟通")
            case "failed": label = tr("Task failed ·", "任务失败")
            case "interrupted": label = tr("Task interrupted ·", "任务中断")
            default: label = tr("Collaborate with", "协作")
            }
            return ("agent", labeled(label, name))
        case "mcpToolCall":
            if f[2] == "search_service.web_run" { return ("search", status(tr("Search the web", "检索网络资料"))) }
            let tool = f[2].isEmpty ? f[1] : f[2]
            return ("tool", status(labeled(tr("Call tool", "调用工具"), clean(tool, limit: 72))))
        case "imageView": return ("tool", labeled(tr("View image", "查看图片"), basename(f[0])))
        case "imageGeneration": return ("tool", tr("Generate image", "生成图片"))
        case "webSearch": return ("search", labeled(tr("Web search", "网络搜索"), clean(f[0], limit: 100)))
        case "sleep":
            let seconds = (Int(f[0]) ?? 0) / 1000
            return ("tool", seconds > 0 ? tr("Wait \(seconds) s", "等待 \(seconds) 秒") : tr("Wait", "等待"))
        case "contextCompaction": return ("tool", tr("Compact context", "压缩上下文"))
        default: return ("", "")
        }
    }

    // Identify the operation from an allow-list. Never display the command or its arguments.
    private static func command(_ raw: String) -> String {
        let shell = raw.components(separatedBy:" -lc ").last ?? raw
        let pieces = shell.split(whereSeparator: { $0.isWhitespace || $0 == "\"" || $0 == "'" })
        let binary = pieces.first?.split(separator: "/").last.map(String.init) ?? ""
        let arg = pieces.dropFirst().first.map(String.init) ?? ""
        switch binary {
        case "git":
            switch arg {
            case "status": return tr("Check Git status", "检查 Git 状态")
            case "diff": return tr("Compare Git changes", "比较 Git 改动")
            case "log": return tr("View commit history", "查看提交记录")
            case "show": return tr("Inspect Git object", "查看 Git 对象")
            case "branch": return tr("View or manage branches", "查看或管理分支")
            case "commit": return tr("Commit changes", "提交改动")
            case "push": return tr("Push changes", "推送代码")
            default: return tr("Run Git", "运行 Git")
            }
        case "npm","pnpm","yarn","bun","swift","cargo":
            let action = arg == "run" ? pieces.dropFirst(2).first.map(String.init) ?? "" : arg
            switch action {
            case "test","check","lint": return tr("Run \(binary) \(action)", "运行 \(binary) \(action)")
            case "build": return tr("Build project · \(binary)", "构建项目 · \(binary)")
            default: return tr("Run \(binary)", "运行 \(binary)")
            }
        case "swiftc","clang","clang++","gcc","g++","tsc","rustc": return tr("Compile · \(binary)", "编译 · \(binary)")
        case "xcodebuild","xcrun","make","cmake","node","sqlite3","python","python3","python3.11","ruby","go","ffmpeg","ffprobe","sips","pytest","xctest","curl","gh","npx","pip","pip3": return tr("Run \(binary)", "运行 \(binary)")
        case "pwd","ls","find","du","stat","wc": return tr("Inspect files and folders", "检查目录与文件")
        case "rg","grep","git-grep": return tr("Search file contents", "搜索文件内容")
        case "cat","sed","head","tail","awk": return tr("Read file contents", "查看文件内容")
        default: return tr("Run terminal command", "执行终端命令")
        }
    }

    private static func basename(_ path: String) -> String {
        clean(path.split(separator: "/").last.map(String.init) ?? "", limit: 90)
    }

    private static let filters: [(NSRegularExpression,String)] = [
        (#"(?is)`{3}.*?(?:`{3}|$)"#, " "),
        (#"(?i)\[([^\]\n]{1,130})\]\([^\)\n]*\)"#, "$1"),
        (#"(?i)(?:[a-z][a-z0-9+.-]{0,16}://)\S+"#, "[link]"),
        (#"(?i)\b(?:Bearer|Basic)\s+[\w.+/=:-]+"#, "•••"),
        (#"(?i)(?:(?:password|passphrase|api[_-]?key|secret|token|authorization|cookie)|密码|密钥|令牌)\s*[\"']?\s*[:=：]\s*[^\n，。]+"#, "•••"),
        (#"(?i)(?:sk-|gh[pousr]_|github_pat_|xox[baprs]-|AKIA)[A-Za-z0-9_+./=-]{8,}|[a-zA-Z0-9_+/-]{42,}={0,2}"#, "•••"),
        (#"[\x60*#]|^[-•]\s+"#, ""),
        (#"\s+"#, " ")
    ].map { (try! NSRegularExpression(pattern:$0.0), $0.1) }

    static func clean(_ raw: String, limit: Int = 260) -> String {
        guard !raw.isEmpty else { return "" }
        var s = String(raw.prefix(2800))
        if let marker = s.range(of: "## My request:",options: .backwards) {
            s = String(s[marker.upperBound...])
        }
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if ["<environment_context>", "<INSTRUCTIONS>", "# AGENTS.md", "::browser-", "<system", "<developer", "<multi_agent", "gAAAAA", "-----BEGIN ", "<permissions"].contains(where:s.hasPrefix) { return "" }
        for (regex, replacement) in filters {
            let range = NSRange(location: 0, length: s.utf16.count)
            if regex.rangeOfFirstMatch(in: s, range: range).location != NSNotFound {
                s = regex.stringByReplacingMatches(in: s, range: range, withTemplate: replacement == "[link]" ? tr("[link]", "[链接]") : replacement)
            }
        }
        s = s.trimmingCharacters(in:.whitespacesAndNewlines)
        if s == "•••" { return "" }
        return s.count > limit ? String(s.prefix(limit - 1)) + "…" : s
    }
}
