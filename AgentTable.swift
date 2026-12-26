import Combine
import SwiftUI

/// Sorting keys are values, including a single consistent time sample for all running agents.
struct AgentMetricRow: Identifiable {
    var children: [AgentMetricRow] = []
    let agent: Agent
    var id: String { agent.id }
    let title: String
    let state: String
    let work: String
    let total: Int
    let rate: Double
    let context: Double
    let calls: Int
    let model: String
    let elapsed: Int
    let live: Bool

    init(_ n: Agent, now: Int) {
        agent = n
        title = n.title
        state = n.state
        work = n.activity.isEmpty ? n.task : n.activity
        total = n.total ?? -1
        rate = n.rate ?? -1
        calls = n.calls ?? -1
        model = n.model
        if let used = n.context, let limit = n.window, limit > 0 {
            context = Double(used) / Double(limit)
        } else { context = -1 }
        live = n.status == "inProgress" && n.startedAt > 0
        if live { elapsed = max(0, now - n.startedAt) }
        else if let duration = n.durationMs { elapsed = max(0, duration) }
        else if let end = n.endedAt, n.startedAt > 0 { elapsed = max(0, end - n.startedAt) }
        else { elapsed = -1 }
    }

    var tokenHint: String {
        func count(_ x: Int?) -> String { x?.formatted() ?? "—" }
        let total = tr("Total", "总计") + " " + count(agent.total)
        let input = tr("Input", "输入") + " " + count(agent.input)
        let cached = tr("Cached", "缓存") + " " + count(agent.cached)
        let output = tr("Output", "输出") + " " + count(agent.output)
        let reasoning = tr("Reasoning", "推理") + " " + count(agent.reasoning)
        return "\(total)\n\(input) · \(cached)\n\(output) · \(reasoning)"
    }

    var duration: String {
        guard elapsed >= 0 else { return "—" }
        let s = elapsed / 1000
        if s >= 3600 { return String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) }
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    // Group before sorting. Input order is the natural order of siblings.
    static func hierarchy(_ nodes: [Agent], now: Int, order: [KeyPathComparator<AgentMetricRow>]) -> [AgentMetricRow] {
        let ids = Set(nodes.map(\.id))
        let groups = Dictionary(grouping: nodes) { n -> String? in
            guard let p = n.parentId, ids.contains(p), p != n.id else { return nil }
            return p
        }
        var seen = Set<String>()
        func children(of id: String?) -> [AgentMetricRow] {
            guard let peers = groups[id] else { return [] }
            var rows = [AgentMetricRow]()
            for n in peers where seen.insert(n.id).inserted {
                var row = AgentMetricRow(n, now: now)
                row.children = children(of: n.id)
                rows.append(row)
            }
            if !order.isEmpty && rows.count > 1 { rows.sort(using: order) }
            return rows
        }
        return children(of: nil)
    }
}

private struct BranchRows: TableRowContent {
    typealias TableRowValue = AgentMetricRow
    let row: AgentMetricRow
    let folded: Binding<Set<String>>
    let searching: Bool

    private var expansion: Binding<Bool> {
        Binding(get: { searching || !folded.wrappedValue.contains(row.id) }, set: { value in
            guard !searching else { return }
            if value { folded.wrappedValue.remove(row.id) }
            else { folded.wrappedValue.insert(row.id) }
        })
    }

    @TableRowBuilder<AgentMetricRow>
    var tableRowBody: some TableRowContent<AgentMetricRow> {
        if row.children.isEmpty {
            TableRow(row)
        } else {
            DisclosureTableRow(row, isExpanded: expansion) {
                ForEach(row.children) { item in
                    BranchRows(row: item, folded: folded, searching: searching)
                }
            }
        }
    }
}

private struct AgentNumber: View {
    let value: String
    init(_ value: String) { self.value = value }
    var body: some View {
        Text(verbatim: value)
            .monospacedDigit()
            .foregroundStyle(value == "—" ? Color.secondary : Color.primary)
            .frame(maxWidth: .infinity, alignment: .trailing)
    }
}

struct AgentTable: View {
    let nodes: [Agent]
    let select: (String) -> Void
    @Binding var folded: Set<String>
    let searching: Bool
    @State private var selection: String?
    @State private var order: [KeyPathComparator<AgentMetricRow>] = []
    @State private var rows: [AgentMetricRow] = []
    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private func refresh(at date: Date = .now) {
        let ms = Int(date.timeIntervalSince1970 * 1000)
        rows = AgentMetricRow.hierarchy(nodes, now: ms, order: order)
    }

    private func tick(_ date: Date) {
        guard order.contains(where: { $0.keyPath == \AgentMetricRow.elapsed }),
              nodes.contains(where: { $0.status == "inProgress" }),
              nodes.contains(where: { $0.status != "inProgress" }) else { return }
        refresh(at: date)
    }

    @ViewBuilder
    private func duration(_ row: AgentMetricRow) -> some View {
        if row.live {
            TimelineView(.periodic(from: .now, by: 1)) { time in
                AgentNumber(row.agent.duration(time.date))
            }
        } else { AgentNumber(row.duration) }
    }

    private func open(_ ids: Set<String>) {
        if let id = ids.first { nodes.first { $0.id == id }?.open() }
    }

    private var table: some View {
        Table(of: AgentMetricRow.self, selection: $selection, sortOrder: $order) {
            TableColumn("Agent", value: \AgentMetricRow.title) { (row: AgentMetricRow) in
                HStack(spacing: 6) {
                    AvatarView(id: row.id, root: row.agent.parentId == nil)
                        .frame(width: 20, height: 20).accessibilityHidden(true)
                    Text(verbatim: row.title).fontWeight(.medium)
                }.help(row.agent.path)
            }.width(min: 156, ideal: 210, max: 420)
            TableColumn(tr("Status", "状态"), value: \AgentMetricRow.state) { (row: AgentMetricRow) in
                AgentStatusLabel(n: row.agent)
            }.width(min: 85, ideal: 93, max: 124)
            TableColumn(tr("Latest Activity", "最近活动"), value: \AgentMetricRow.work) { (row: AgentMetricRow) in
                Text(verbatim: row.work.isEmpty ? "—" : row.work).help(row.work)
            }.width(min: 116, ideal: 220)
            TableColumn("Tokens", value: \AgentMetricRow.total) { (row: AgentMetricRow) in
                AgentNumber(amount(row.agent.total)).help(row.tokenHint)
            }.width(min: 58, ideal: 70, max: 120)
            TableColumn(tr("Tok/s", "输出/s"), value: \AgentMetricRow.rate) { (row: AgentMetricRow) in
                AgentNumber(row.rate >= 0 ? String(format: "%.1f", row.rate) : "—")
                    .help(tr("Estimated output tokens per second over the last 60 seconds", "近 60 秒的估算输出速度（tokens/s）"))
            }.width(min: 53, ideal: 63, max: 96)
            TableColumn(tr("Context", "上下文"), value: \AgentMetricRow.context) { (row: AgentMetricRow) in
                AgentNumber(row.context < 0 ? "—" : String(format: "%.0f%%", row.context * 100))
                    .help("\(row.agent.context?.formatted() ?? "—") / \(row.agent.window?.formatted() ?? "—")")
            }.width(min: 63, ideal: 72, max: 96)
            TableColumn(tr("Calls", "调用"), value: \AgentMetricRow.calls) { (row: AgentMetricRow) in
                AgentNumber(row.agent.calls?.formatted() ?? "—")
                    .help(tr("Tool calls", "工具调用次数"))
            }.width(min: 44, ideal: 53, max: 92)
            TableColumn(tr("Time", "用时"), value: \AgentMetricRow.elapsed) { (row: AgentMetricRow) in
                duration(row)
            }.width(min: 56, ideal: 65, max: 102)
            TableColumn(tr("Model", "模型"), value: \AgentMetricRow.model) { (row: AgentMetricRow) in
                Text(verbatim: row.model.isEmpty ? "—" : row.model)
                    .truncationMode(.middle).help(row.model + " " + row.agent.effort)
            }.width(min: 64, ideal: 106, max: 232)
            TableColumn("") { (row: AgentMetricRow) in
                Button { row.agent.open() } label: {
                    Image(systemName: "arrow.up.forward.square").frame(width: 22, height: 20)
                }.buttonStyle(.borderless).help(tr("Open in Codex", "在 Codex 中打开")).accessibilityLabel(tr("Open in Codex", "在 Codex 中打开"))
            }.width(24)
        } rows: {
            ForEach(rows) { row in
                BranchRows(row: row, folded: $folded, searching: searching)
            }
        }
    }

    var body: some View {
        table
            .tableStyle(.inset(alternatesRowBackgrounds: true))
            .font(.system(size: 12))
            .lineLimit(1)
            .environment(\.defaultMinListRowHeight, 25)
            .onChange(of: nodes, initial: true) { refresh() }
            .onChange(of: order) { refresh() }
            .onReceive(clock) { tick($0) }
            .onChange(of: selection) { _, id in if let id { select(id) } }
            .contextMenu(forSelectionType: String.self) { ids in
                if !ids.isEmpty { Button(tr("Open in Codex", "在 Codex 中打开")) { open(ids) } }
            } primaryAction: { ids in open(ids) }
    }
}
