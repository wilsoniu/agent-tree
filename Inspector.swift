import SwiftUI
import AppKit

struct AgentStatusLabel: View {
    let n: Agent
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: n.stateGlyph)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(n.tint)
                .frame(width: 13)
                .accessibilityHidden(true)
            Text(verbatim: n.state)
                .foregroundStyle(.primary)
                .font(.system(size: 11, weight: .medium))
        }
        .fixedSize()
    }
}

struct Inspector: View {
    let n: Agent
    let all: [Agent]
    let close: () -> Void
    let select: (String) -> Void
    @State private var copied = false
    @State private var childrenExpanded = false
    @State private var showTokens = false

    private var parent: Agent? { all.first { $0.id == n.parentId } }

    var body: some View {
        let children = all.filter { $0.parentId == n.id }
        return VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 11) {
                    identity
                    metadata
                    if hasStats {
                        Divider()
                        metrics
                    }
                    if !children.isEmpty {
                        Divider()
                        directReports(children)
                    }
                    Divider()
                    activity
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(13)
            }.id(n.id)
            Divider()
            Button { n.open() } label: {
                Label(tr("Open in Codex", "在 Codex 中打开"), systemImage: "arrow.up.forward.app")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .padding(11)
        }
        .font(.system(size: 12))
        .onChange(of: n.id) {
            copied = false
            childrenExpanded = false
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            AvatarView(id: n.id, root: n.parentId == nil)
                .frame(width: 20, height: 20).accessibilityHidden(true)
            Text(verbatim: n.title).font(.headline).lineLimit(1).help(n.title)
            Spacer(minLength: 0)
            AgentStatusLabel(n: n)
            Button {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                copied = pasteboard.setString("codex://threads/" + n.id, forType: .string)
            } label: {
                Image(systemName: copied ? "checkmark" : "link").frame(width: 16, height: 20)
            }
            .help(copied ? tr("Copied", "已复制") : tr("Copy chat link", "复制对话链接"))
            .accessibilityLabel(tr("Copy chat link", "复制对话链接"))
            .task(id: copied) {
                if copied {
                    try? await Task.sleep(for: .seconds(1.5))
                    if !Task.isCancelled { copied = false }
                }
            }
            Button(action: close) { Image(systemName: "xmark.circle.fill").frame(width: 16, height: 20) }
                .help(tr("Close details", "关闭详情")).accessibilityLabel(tr("Close details", "关闭详情"))
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12).frame(height: 38)
    }

    private func relation(_ agent: Agent, isParent: Bool) -> some View {
        Button { select(agent.id) } label: {
            HStack(spacing: 6) {
                if isParent {
                    Text(tr("Parent", "上级")).foregroundStyle(.secondary).font(.caption).fixedSize()
                }
                AvatarView(id: agent.id, root: agent.parentId == nil)
                    .frame(width: 20, height: 20).accessibilityHidden(true)
                Text(verbatim: agent.title).lineLimit(1)
                Spacer(minLength: 0)
                AgentStatusLabel(n: agent)
                Image(systemName: isParent ? "arrow.turn.up.left" : "chevron.right")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            .padding(.vertical, 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help((isParent ? tr("View parent", "查看上级") : tr("View subagent", "查看下级")) + " · " + agent.path)
    }

    private func directReports(_ children: [Agent]) -> some View {
        DisclosureGroup(tr("Direct subagents (\(children.count))", "直接下级（\(children.count)）"), isExpanded: $childrenExpanded) {
            LazyVStack(spacing: 2) {
                ForEach(children) { child in relation(child, isParent: false) }
            }
            .padding(.top, 4)
        }
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let parent { relation(parent, isParent: true) }
            if !n.task.isEmpty {
                Text(verbatim: n.task).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            if n.status == "stale" {
                Text(tr("No recent activity. No completion recorded.", "近期没有活动，尚未收到结束记录。")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func row(_ key: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(verbatim: key).foregroundStyle(.secondary).fixedSize()
            Spacer(minLength: 0)
            Text(verbatim: value).multilineTextAlignment(.trailing).monospacedDigit()
                .textSelection(.enabled).lineLimit(2).truncationMode(.middle).help(value)
        }
    }

    private func time(_ ms: Int, date: Bool = false) -> String {
        let style = Date.FormatStyle(date: date ? .abbreviated : .omitted, time: .standard,
                                     locale: Locale(identifier: tr("en_US", "zh_Hans_CN")))
        return Date(timeIntervalSince1970: Double(ms) / 1000).formatted(style)
    }

    private var metadata: some View {
        VStack(spacing: 5) {
            if !n.path.isEmpty { row(tr("Path", "路径"), n.path) }
            if !n.model.isEmpty { row(tr("Model", "模型"), n.model) }
            if !n.effort.isEmpty { row(tr("Reasoning effort", "推理强度"), n.effort) }
            if n.startedAt > 0 {
                row(tr("Turn started", "本轮开始"), time(n.startedAt, date: true))
                if n.status == "inProgress" {
                    TimelineView(.periodic(from: .now, by: 1)) { tick in
                        row(tr("Duration", "本轮耗时"), n.duration(tick.date))
                    }
                } else if n.durationMs != nil { row(tr("Duration", "本轮耗时"), n.duration(.now)) }
                if let ended = n.endedAt { row(tr("Turn ended", "本轮结束"), time(ended, date: true)) }
            }
        }
    }

    private var hasStats: Bool {
        n.total != nil || n.context != nil || n.rate != nil || n.calls != nil || n.turns != nil || n.input != nil || n.output != nil
    }

    private var tokenDetails: some View {
        VStack(spacing: 4) {
            if let input = n.input { row(tr("Input", "输入"), input.formatted()) }
            if let cached = n.cached {
                if let input = n.input, input > 0, cached >= 0, cached <= input {
                    let percent = String(format: "%.1f%%", Double(cached) * 100 / Double(input))
                    row(tr("Cached input", "缓存输入"), cached.formatted() + " · " + percent)
                        .help(tr("Share of input tokens served from cache", "缓存输入占全部输入的比例"))
                } else { row(tr("Cached input", "缓存输入"), cached.formatted()) }
            }
            if let output = n.output { row(tr("Output", "输出"), output.formatted()) }
            if let reasoning = n.reasoning { row(tr("Reasoning", "推理"), reasoning.formatted()) }
        }
    }

    @ViewBuilder private var tokenSummary: some View {
        if let total = n.total {
            if n.input == nil && n.output == nil && n.cached == nil && n.reasoning == nil {
                row(tr("Total tokens", "Token 总量"), total.formatted())
            } else {
                DisclosureGroup(isExpanded: $showTokens) {
                    tokenDetails.padding(.top, 4).font(.caption)
                } label: { row(tr("Total tokens", "Token 总量"), total.formatted()) }
            }
        } else { tokenDetails }
    }

    private var metrics: some View {
        VStack(alignment: .leading, spacing: 6) {
            tokenSummary
            if let rate = n.rate, rate.isFinite {
                row(tr("Output (60s)", "近 60 秒输出"), String(format: "≈ %.1f tok/s", rate))
            }
            if let context = n.context {
                if let window = n.window, window > 0 {
                    let fraction = Double(context) / Double(window)
                    row(tr("Context", "上下文"), context.formatted() + " / " + window.formatted())
                    ProgressView(value: min(1, max(0, fraction)))
                        .controlSize(.small).accessibilityLabel(tr("Context usage", "上下文占用"))
                        .help(String(format: "%.1f%%", fraction * 100))
                } else { row(tr("Context", "上下文"), context.formatted()) }
            }
            if let calls = n.calls { row(tr("Tool calls", "工具调用"), calls.formatted()) }
            if let turns = n.turns { row(tr("Turns", "对话轮次"), turns.formatted()) }
        }
    }

    private func symbol(_ kind: String) -> String {
        switch kind {
        case "agent": return "person.2"
        case "user": return "person"
        case "message": return "text.bubble"
        case "search": return "magnifyingglass"
        case "file": return "doc"
        default: return "terminal"
        }
    }

    private var activity: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(tr("Recent activity", "最近活动")).font(.system(size: 12, weight: .semibold))
            if n.events.isEmpty {
                Text(verbatim: n.activity.isEmpty ? tr("No activity yet", "暂无活动记录") : n.activity).foregroundStyle(.secondary)
            }
            ForEach(Array(n.events.enumerated()), id: \.offset) { entry in
                let event = entry.element
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: symbol(event.kind)).frame(width: 15)
                        .foregroundStyle(.secondary).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: time(event.time)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        Text(verbatim: event.text).lineSpacing(1)
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    }
                }
            }
        }
    }
}
