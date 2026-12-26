import SwiftUI
import AppKit
import Combine

/// Remember positions separately from the values refreshed by the reader.
struct SidebarOrder {
    static func running(_ sessions: [Session], after previous: [String]) -> [String] {
        let live = sessions.filter { !$0.archived && $0.live }
        let current = Set(live.map(\.id))
        let known = Set(previous)
        let arrivals = live.filter { !known.contains($0.id) }.sorted {
            $0.updatedAt == $1.updatedAt ? $0.id < $1.id : $0.updatedAt > $1.updatedAt
        }
        return previous.filter(current.contains) + arrivals.map(\.id)
    }
    static func refreshed(_ rows: [Session], from newest: [String: Session]) -> [Session] {
        rows.map { newest[$0.id] ?? $0 }
    }
}

struct Sidebar: View {
    let sessions: [Session]
    @Binding var selection: String?
    @Binding var query: String
    @Binding var paused: Bool
    let refresh: () -> Void
    @State private var filter = Filter.recent
    @FocusState private var searching: Bool
    @State private var runningIDs: [String] = []
    @State private var hoverRows: [Group]?

    private enum Filter: CaseIterable, Hashable {
        case recent, active, archived
        var title: String {
            switch self {
            case .recent: return tr("Recent", "最近")
            case .active: return tr("Active", "活跃")
            case .archived: return tr("Archive", "归档")
            }
        }
    }
    private enum Period: CaseIterable, Hashable {
        case live, today, yesterday, week, earlier
        var title: String {
            switch self {
            case .live: return tr("Running", "正在运行")
            case .today: return tr("Today", "今天")
            case .yesterday: return tr("Yesterday", "昨天")
            case .week: return tr("Last 7 Days", "过去 7 天")
            case .earlier: return tr("Earlier", "更早")
            }
        }
    }
    private struct Group: Identifiable {
        let period: Period
        let items: [Session]
        var id: Period { period }
    }

    private func groups(_ order: [String]) -> [Group] {
        let key = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let week = calendar.date(byAdding: .day, value: -6, to: today) ?? today
        let matches = sessions.filter { item in
            switch filter {
            case .recent: guard !item.archived else { return false }
            case .active: guard !item.archived && item.live else { return false }
            case .archived: guard item.archived else { return false }
            }
            return key.isEmpty || [item.title, item.project, item.cwd, item.id].contains {
                $0.localizedCaseInsensitiveContains(key)
            }
        }
        var sorted = Dictionary(grouping: matches) { item -> Period in
            if item.live && !item.archived { return .live }
            let date = Date(timeIntervalSince1970: Double(item.updatedAt) / 1000)
            if calendar.isDateInToday(date) { return .today }
            if calendar.isDateInYesterday(date) { return .yesterday }
            return date >= week ? .week : .earlier
        }
        // Store already sorts history by date. Running rows keep their positions
        // when one of their agents produces a new event.
        if let rows = sorted[.live] {
            let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
            sorted[.live] = order.compactMap { byID[$0] }
        }
        return Period.allCases.compactMap { period in
            sorted[period].map { Group(period: period, items: $0) }
        }
    }

    private func displayedGroups(_ order: [String]) -> [Group] {
        guard let frozen = hoverRows, !frozen.isEmpty else { return groups(order) }
        let latest = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })
        return frozen.map { group in
            Group(period: group.period, items: SidebarOrder.refreshed(group.items, from: latest))
        }
    }

    var body: some View {
        let order = SidebarOrder.running(sessions, after: runningIDs)
        let sections = displayedGroups(order)
        let count = sections.reduce(0) { $0 + $1.items.count }
        let sessionCount = count == 1 ? tr("1 session", "1 个会话") : tr("\(count) sessions", "\(count) 个会话")
        let pauseLabel = paused ? tr("Resume Live Updates", "继续实时更新") : tr("Pause Live Updates", "暂停实时更新")
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField(tr("Sessions or projects", "搜索会话或项目"), text: $query)
                        .textFieldStyle(.plain)
                        .focused($searching)
                        .onExitCommand {
                            if query.isEmpty { searching = false } else { query = "" }
                        }
                    if !query.isEmpty {
                        Button { query = ""; searching = true } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(tr("Clear Search", "清除搜索"))
                    }
                }
                .padding(.horizontal, 9).frame(height: 29)
                .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(searching ? Color.accentColor : .clear, lineWidth: 1.5))
                Picker(tr("Filter Sessions", "会话筛选"), selection: $filter) {
                    ForEach(Filter.allCases, id: \.self) { mode in Text(mode.title).tag(mode) }
                }.labelsHidden().pickerStyle(.segmented).controlSize(.small)
            }
            .padding(.horizontal, 13).padding(.vertical, 9)
            List(selection: $selection) {
                ForEach(sections) { group in
                    Section(group.period.title) {
                        ForEach(group.items) { item in
                            sessionRow(item)
                                .tag(item.id)
                                .contextMenu {
                                    Button(tr("Open in Codex", "在 Codex 中打开")) { openThread(item.id) }
                                    Button(tr("Copy Chat Link", "复制对话链接")) {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString("codex://threads/" + item.id, forType: .string)
                                    }
                                }
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .onHover { inside in hoverRows = inside ? sections : nil }
            .onChange(of: order, initial: true) { _, ids in
                if ids != runningIDs { runningIDs = ids }
                if hoverRows?.isEmpty == true && !sections.isEmpty { hoverRows = sections }
            }
            .onChange(of: query) { _, _ in
                if hoverRows != nil { hoverRows = groups(order) }
            }
            .onChange(of: filter) { _, _ in
                if hoverRows != nil { hoverRows = groups(order) }
            }
            .environment(\.defaultMinListRowHeight, 37)
            .overlay {
                if sections.isEmpty {
                    Text(query.isEmpty ? (filter == .active ? tr("No active sessions", "没有活跃会话") : tr("No sessions", "暂无会话")) : tr("No matching sessions", "没有匹配的会话"))
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            Divider().padding(.horizontal, 12)
            HStack(spacing: 12) {
                Text(paused ? tr("Paused", "已暂停") : sessionCount)
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button { paused.toggle() } label: {
                    Image(systemName: paused ? "play.fill" : "pause.fill").frame(width: 16, height: 20)
                }.help(pauseLabel)
                    .accessibilityLabel(pauseLabel)
                Button(action: refresh) {
                    Image(systemName: "arrow.clockwise").frame(width: 16, height: 20)
                }.help(tr("Refresh Now", "立即刷新")).accessibilityLabel(tr("Refresh Now", "立即刷新"))
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("sessionSearch"))) { _ in
            searching = true
        }
    }

    private func sessionRow(_ item: Session) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title.isEmpty ? tr("Untitled Session", "未命名会话") : item.title)
                    .font(.system(size: 13, weight: .medium))
                Text(item.project.isEmpty ? tr("Local", "本地") : item.project)
                    .font(.caption).foregroundStyle(.secondary)
            }
            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            if item.live {
                Circle().fill(AgentColor.adaptive("inProgress")).frame(width: 6, height: 6)
                    .accessibilityLabel(tr("Running", "运行中"))
            }
            if item.count > 0 {
                Text(item.live ? "\(item.active)/\(item.count)" : "\(item.count)")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .fixedSize().help(tr("\(item.active) of \(item.count) subagents active", "活跃子 Agent \(item.active) 个，共 \(item.count) 个"))
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .help(item.title)
    }
}
