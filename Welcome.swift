import AppKit
import Combine
import SwiftUI

enum CodexPaths {
    static let home: URL = {
        if let raw = ProcessInfo.processInfo.environment["CODEX_HOME"], !raw.isEmpty {
            let path = (raw as NSString).expandingTildeInPath
            if path.hasPrefix("/") { return URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL }
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true)
    }()
    static var label: String {
        let standard = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
        return home.path == standard.path ? "~/.codex" : home.path
    }
}

enum StarterText {
    static var presets: [(Int, String)] {
        [(3,tr("Small fixes","小修排查")), (8,tr("Features","功能开发")),
         (16,tr("Multi-module","跨模块开发")), (32,tr("Refactoring","大型重构")),
         (48,tr("Batch review","批量审查"))]
    }
    static func parse(_ text: String) -> Int? {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.utf8.allSatisfy({ (48...57).contains($0) }), let value = Int(s), value > 0 else { return nil }
        return value
    }
    static func tryIt(_ target: Int) -> String {
        let jobs = [tr("project structure","项目结构"), tr("build and tests","构建与测试"),
                    tr("highest-priority risks","优先处理的风险")].prefix(min(target, 3))
        let noun = jobs.count == 1 ? "subagent" : "subagents"
        return tr(
            "Review this project in read-only mode. Assign \(jobs.count) \(noun), one per topic (\(jobs.joined(separator: ", "))). Verify findings against existing files and cite their paths. Do not edit files, start services, or publish anything. Have the lead agent summarize the findings and list anything left unverified.",
            "请只读检查当前项目，派 \(jobs.count) 个子 Agent 分别检查「\(jobs.joined(separator: "」「"))」。用现有文件核实并给出路径，不改文件，不启动服务，不发布。由主 Agent 汇总并指出哪些没有验证。"
        )
    }
    static func setup(_ target: Int) -> String {
        let workload = target == 1
            ? tr("Use at most one subagent and handle the rest sequentially as needed.","最多派一个子 Agent，按需串行处理其余工作。")
            : tr("For complex tasks, proactively launch a few subagents in parallel for independent work. When slots are available, subagents handling large components should delegate to their own subagents and verify the results.","复杂任务优先主动并行分工，从少量独立子任务开始。有空余名额时，负责大模块的子 Agent 应继续向下分工并验证结果。")
        let noun = target == 1 ? "subagent" : "subagents"
        return tr("""
        Set the local Codex concurrency limit to \(target) \(noun) per session, excluding the lead agent. Only change the global Codex home (CODEX_HOME if set, otherwise ~/.codex). Leave the current project untouched.

        1. Check the installed version, existing settings and organization policies. Back up each file before editing it. In config.toml under [agents], set max_concurrent_threads_per_session = \(target) as the only limit. Use max_threads instead if the installed version only supports that key. If settings conflict, subagents are disabled or a policy restricts this change, explain and ask me before proceeding.
        2. Update the active global AGENTS.override.md or AGENTS.md. Create AGENTS.md if neither exists. Handle simple tasks directly. \(workload) All levels share a limit of \(target) \(noun). Use only as many as needed. Assign one writer per file at a time. The lead agent integrates and verifies the results.
        3. Preserve unrelated settings, comments and permissions. Keep secrets private. Validate the configuration and report the changes, backup locations, recovery steps and how to verify them in a new session. Do not launch a batch of agents to test the limit.
        """, """
        请把本机 Codex 的单会话子 Agent 并发上限设为 \(target) 个，不含主 Agent。只调整全局 Codex 主目录（优先 CODEX_HOME，默认 ~/.codex），不修改当前项目。

        1. 先核实本机版本、已有设置和组织限制，备份需要修改的文件。将 config.toml 的 [agents] 下 max_concurrent_threads_per_session = \(target) 设为唯一有效上限。旧版若只支持 max_threads，使用该键，避免重复。发现冲突、禁用或组织限制时，先说明并征求我的意见。
        2. 在有效的全局 AGENTS.override.md 或 AGENTS.md 里更新分工规则，缺失时新建 AGENTS.md。简单任务直接完成。\(workload) 各层合计最多 \(target) 个子 Agent，按需使用，无需开满。每个文件同一时间只由一个人写入，主 Agent 负责整合验证。
        3. 保留其他设置、注释和权限，勿输出密钥。验证配置并报告变更、备份和恢复方式，说明如何在新会话验证。不启动批量任务做测试。
        """)
    }
    static func draftURL(_ text: String) -> URL? {
        guard !text.isEmpty, let encoded = text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
        return URL(string: "codex://new?prompt=" + encoded)
    }
}

final class SetupSession: ObservableObject {
    @Published var check: SetupCheck?
    @Published var busy = false
    private var revision = 0
    func refresh() {
        revision += 1
        let current = revision
        busy = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = SetupCheck.read(home: CodexPaths.home)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.revision == current else { return }
                self.check = result
                self.busy = false
            }
        }
    }
}

private struct Crew: View {
    var body: some View {
        HStack(spacing: 7) {
            AvatarView(id:"lead",root:true).frame(width:35,height:35)
            Image(systemName:"arrow.triangle.branch").font(.system(size:14,weight:.medium))
            ForEach(["atlas-6","pixel-7","mars-0","sage-5"],id:\.self){ id in
                AvatarView(id:id,root:false).frame(width:26,height:26)
            }
        }.accessibilityHidden(true)
    }
}

struct Welcome: View {
    @ObservedObject var session: SetupSession
    @AppStorage("appLanguage") private var language = "auto"
    let close: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var page: Int
    @State private var showingText: Bool
    @State private var edited: String?
    @State private var message = ""
    @State private var failed = false
    @FocusState private var typing: Bool
    init(session: SetupSession, close: @escaping () -> Void, page: Int = 0, preview: Bool = false) {
        self.session = session
        self.close = close
        _page = State(initialValue: page)
        _showingText = State(initialValue: preview)
    }
    private var dark: Bool { scheme == .dark }
    private func ink(_ light: Int, _ darkColor: Int) -> Color { Color(nsColor:NSColor(hex:dark ? darkColor : light)) }
    private var paper: Color { ink(0xFAFAFC,0x1C1D21) }
    private var panel: Color { ink(0xEBECF1,0x2C2E34) }
    private var primary: Color { ink(0x15161B,0xFAFAFF) }
    private var detail: Color { ink(0x454854,0xD5D8E2) }
    private var blue: Color { ink(0x0059BC,0x8DC6FF) }
    private var green: Color { ink(0x00654A,0x66F0C0) }
    private var amber: Color { ink(0x864400,0xFFD17A) }
    private var example: Bool { page == 1 }
    private var selected: String { edited ?? String(session.check?.limit ?? 3) }
    private var target: Int? { StarterText.parse(selected) }
    private var exampleCount: Int { min(3, target ?? 3, session.check?.limit ?? 3) }
    private var prompt: String {
        if example { return StarterText.tryIt(exampleCount) }
        guard let target, session.check != nil else { return "" }
        return StarterText.setup(target)
    }
    private func clearFeedback() { message = ""; failed = false }
    private func choose(_ value: String) { edited = value; clearFeedback() }
    private func copyPrompt(fallback: Bool = false) {
        guard !prompt.isEmpty else { return }
        let board = NSPasteboard.general
        board.clearContents()
        failed = !board.setString(prompt, forType:.string)
        if failed { message = tr("Select the text in the preview and copy it manually.","请在预览中手动选择并复制文字。") }
        else if fallback { message = tr("Couldn’t open Codex. The prompt was copied so you can paste it manually.","未能打开 Codex，已复制提示词，请手动粘贴。") }
        else { message = tr("Copied. Paste the prompt into Codex and send it.","已复制，请到 Codex 粘贴并发送。") }
    }
    private func openDraft() {
        guard let url = StarterText.draftURL(prompt) else { return }
        let workspace = NSWorkspace.shared
        guard workspace.urlForApplication(toOpen:url) != nil, workspace.open(url) else { copyPrompt(fallback:true); return }
        failed = false
        message = tr("Codex opened. Review the draft before sending.","已打开 Codex，请核对草稿后发送。")
    }
    private func statusRow(_ title:String, file:String, value:String, good:Bool) -> some View {
        HStack(spacing:10) {
            Image(systemName:good ? "checkmark.circle.fill":"info.circle.fill")
                .font(.system(size:16)).foregroundStyle(good ? green:blue)
            VStack(alignment:.leading,spacing:2) {
                Text(verbatim:title).font(.system(size:13,weight:.semibold)).foregroundStyle(primary)
                Text(verbatim:CodexPaths.label+"/"+file).font(.system(size:11.5,design:.monospaced))
                    .foregroundStyle(detail).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength:4)
            Text(verbatim:value).font(.system(size:12,weight:.medium))
                .foregroundStyle(good ? green:detail).multilineTextAlignment(.trailing)
                .frame(maxWidth:220,alignment:.trailing).lineLimit(2)
        }.padding(.horizontal,13).frame(height:48)
    }
    private func configStatus(_ r: SetupCheck) -> String {
        if r.conflict { return tr("Conflicting settings","设置有冲突") }
        if r.enabled == false { return tr("Subagents disabled","已关闭多 Agent") }
        if let issue = r.configProblem {
            switch issue {
            case "未设置子 Agent 并发上限", "未找到 config.toml": return tr("Codex default","由 Codex 决定")
            case "无法读取 config.toml": return tr("Can’t read config.toml",issue)
            case "配置含多行字符串，请核对并发设置": return tr("Check the limit manually (multiline strings found)",issue)
            case "请使用普通 [agents] 配置表": return tr("Use a standard [agents] table",issue)
            case "请核对 agents 内联配置": return tr("Check the inline agents table",issue)
            case "enabled 应为 true 或 false": return tr("Set enabled to true or false",issue)
            case "并发上限应为正整数": return tr("Use a positive whole number",issue)
            default: return tr("Check the [agents] settings",issue)
            }
        }
        if let count = r.limit { return tr("Current limit: \(count)","当前 \(count) 个") }
        return tr("Codex default","由 Codex 决定")
    }
    private func guidanceStatus(_ r: SetupCheck) -> String {
        if let issue = r.instructionProblem, !issue.hasPrefix("未确认") {
            if issue.hasPrefix("未找到") { return tr("File not found",issue) }
            if issue.hasSuffix("为空") { return tr("File is empty",issue) }
            return tr("Can’t read the file",issue)
        }
        if r.guidance && r.nested { return tr("Parallel and nested delegation found","已识别并行与下级分工") }
        if r.guidance { return tr("Parallel delegation found","已识别主动并行") }
        return tr("No proactive delegation found","未识别到主动分工")
    }
    private var chooser: some View {
        VStack(alignment:.leading,spacing:9) {
            HStack(spacing:8) {
                Text(tr("Choose a limit","按工作选择上限")).font(.system(size:15,weight:.semibold)).foregroundStyle(primary)
                Spacer()
                Text(tr("Custom","自定义")).foregroundStyle(detail)
                TextField(tr("Count","数量"),text:Binding(get:{selected},set:choose))
                    .focused($typing).frame(width:76).textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing).monospacedDigit().accessibilityLabel(tr("Subagent limit per session","单会话子 Agent 上限"))
                Text(tr(target == 1 ? "subagent":"subagents","个")).foregroundStyle(detail)
            }
            HStack(spacing:7) {
                ForEach(StarterText.presets,id:\.0) { count, title in
                    let active = count == target
                    Button {
                        typing = false
                        choose(String(count))
                    } label: {
                        VStack(spacing:3) {
                            Text(String(count)).font(.system(size:19,weight:.bold,design:.rounded))
                            Text(verbatim:title).font(.system(size:12,weight:.medium))
                        }.frame(maxWidth:.infinity).frame(height:59)
                        .foregroundStyle(active ? Color.white : primary)
                        .background(active ? Color(nsColor:NSColor(hex:0x075BC5)) : panel,in:.rect(cornerRadius:10))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(tr("\(title), \(count) subagents","\(title)，\(count) 个"))
                        .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            Text(target == nil ? tr("Enter a whole number greater than zero.","请输入大于 0 的整数。") : tr("These are suggestions. Codex sets the default. More agents can increase usage.","以上是工作建议。未设置时由 Codex 决定上限，并发越多，用量可能越高。"))
                .font(.system(size:12)).foregroundStyle(target == nil ? amber:detail)
        }
    }
    @ViewBuilder private var checkPanel: some View {
        if let r = session.check {
            VStack(spacing:0) {
                statusRow(tr("Per-session limit","单会话并发上限"),file:"config.toml",value:configStatus(r),good:r.configReady)
                Divider().padding(.leading,39)
                statusRow(tr("Proactive delegation","主动分工"),file:r.instructionFile,value:guidanceStatus(r),good:r.guidance)
            }.background(panel,in:.rect(cornerRadius:12))
            chooser
            HStack {
                Button(tr("Preview prompt","查看提示词")){showingText=true}.disabled(prompt.isEmpty)
                Spacer()
                Link(tr("Codex docs","官方配置说明"),destination:URL(string:"https://learn.chatgpt.com/docs/agent-configuration/subagents")!)
                Button {session.refresh();clearFeedback()} label:{Label(session.busy ? tr("Checking","检查中"):tr("Check again","重新检查"),systemImage:"arrow.clockwise")}
                    .disabled(session.busy)
            }.buttonStyle(.plain).foregroundStyle(blue).font(.system(size:12.5))
        } else { ProgressView(tr("Checking local settings…","检查本机并行设置…")).frame(maxWidth:.infinity,minHeight:185) }
    }
    private func tip(_ glyph:String, _ title:String, _ body:String) -> some View {
        HStack(spacing:14) {
            Image(systemName:glyph).font(.system(size:19,weight:.medium)).foregroundStyle(blue).frame(width:26)
            VStack(alignment:.leading,spacing:4) {
                Text(verbatim:title).font(.system(size:14,weight:.semibold)).foregroundStyle(primary)
                Text(verbatim:body).font(.system(size:13)).foregroundStyle(detail).fixedSize(horizontal:false,vertical:true)
            }
            Spacer(minLength:0)
        }
    }
    private var howTo: some View {
        VStack(alignment:.leading,spacing:20) {
            tip("rectangle.stack",tr("Start with a session","从一个会话开始"),
                tr("Send a task in Codex, then press ⌘K here to find it. Click a card for details and usage. Double-click to open the conversation.","在 Codex 发送任务。回来按 ⌘K 找到会话，单击卡片看详情和用量，双击进入对话。"))
            tip("point.3.connected.trianglepath.dotted",tr("Trace a branch","找到分支"),
                tr("Hover to trace parents. Press ⌘F to find an agent. Pan with two fingers or pinch to zoom. Use ⌘0 to fit the tree or ⌘9 for 100%.","悬停追溯上级，⌘F 搜索 Agent。双指平移或捏合，⌘0 看全图，⌘9 恢复 100%。"))
            tip("tablecells",tr("Compare metrics","比较运行指标"),
                tr("Press ⌘2 for the table. Click arrows to expand branches or column headers to sort siblings. Press ⌘1 for the canvas.","⌘2 打开层级列表，点箭头展开下级，点列名在同级内排序。⌘1 返回画布。"))
            Divider()
            HStack {
                let noun = exampleCount == 1 ? "subagent" : "subagents"
                Text(tr("Try a read-only review with \(exampleCount) \(noun).","示例会让 \(exampleCount) 个子 Agent 只读检查项目。")).foregroundStyle(detail)
                Spacer()
                Button(tr("Preview example","查看示例")){showingText=true}.buttonStyle(.plain).foregroundStyle(blue)
            }
        }.padding(.top,6)
    }
    var body: some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {
                Crew().foregroundStyle(detail)
                Spacer()
                Picker(tr("Language","语言"),selection:$language) {
                    Text(tr("Automatic", "跟随系统")).tag("auto")
                    Text("English").tag("en")
                    Text("简体中文").tag("zh")
                }.labelsHidden().pickerStyle(.menu).fixedSize()
                    .onChange(of:language){_,_ in clearFeedback()}
                Button(action:close){Image(systemName:"xmark.circle.fill").font(.system(size:18)).foregroundStyle(detail)}
                    .buttonStyle(.plain).accessibilityLabel(tr("Close guide","关闭使用指南")).keyboardShortcut(.cancelAction)
            }
            HStack(alignment:.firstTextBaseline) {
                Text(showingText ? (example ? tr("Try a parallel review","试试并行检查"):tr("Setup prompt","配置提示词")):tr("Welcome to Agent Tree","欢迎使用 Agent Tree"))
                    .font(.system(size:23,weight:.bold)).foregroundStyle(primary)
                Spacer()
                Link(destination: projectURL) {
                    Label(tr("Built by Wilson", "由 Wilson 开发"), systemImage: "star")
                }.font(.system(size:12,weight:.medium)).foregroundStyle(blue)
                    .help(tr("Star on GitHub", "在 GitHub 上加星"))
            }
            if showingText {
                ScrollView {
                    Text(verbatim:prompt).font(.system(size:14)).foregroundStyle(primary)
                        .textSelection(.enabled).lineSpacing(4).fixedSize(horizontal:false,vertical:true)
                        .frame(maxWidth:.infinity,alignment:.leading).padding(15)
                }.background(panel,in:.rect(cornerRadius:12))
            } else {
                Picker(tr("Guide","引导"),selection:$page) {
                    Text(tr("Parallel work","并行设置")).tag(0)
                    Text(tr("Quick start","快速上手")).tag(1)
                }.labelsHidden().pickerStyle(.segmented).onChange(of:page){_,_ in clearFeedback()}
                if example { howTo } else { checkPanel }
            }
            Spacer(minLength:0)
            Text(message.isEmpty ? tr("Edit the draft before sending. Agent Tree leaves your Codex settings unchanged.","仅预填新对话，发送前可修改。Agent Tree 不会改动本机配置。") : message)
                .foregroundStyle(message.isEmpty ? detail : (failed ? amber:green)).font(.system(size:12))
            HStack(spacing:10) {
                if showingText { Button(tr("Back","返回")){showingText=false} }
                else { Button(tr("Open dashboard","进入面板"),action:close) }
                Spacer()
                Button(tr("Copy prompt","复制提示词")){copyPrompt()}.disabled(prompt.isEmpty)
                Button(action:openDraft) {
                    Label(tr("Draft in Codex","填入 Codex"),systemImage:"arrow.up.forward.app").foregroundStyle(.white)
                        .padding(.horizontal,15).frame(height:32)
                        .background(Color(nsColor:NSColor(hex:0x075BC5)),in:Capsule())
                }.buttonStyle(.plain).keyboardShortcut(.defaultAction)
                    .disabled(prompt.isEmpty).opacity(prompt.isEmpty ? 0.45:1)
            }.controlSize(.large)
        }
        .padding(24).frame(width:552,height:535,alignment:.topLeading)
        .background(paper)
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
            if !session.busy { session.refresh() }
        }
    }
}
