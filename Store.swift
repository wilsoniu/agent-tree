import Foundation
import SQLite3

private struct StoreError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}

// A snapshot has one short-lived SELECT spanning both databases. Never keep
// transactions open across polls: Codex must be free to checkpoint its WAL.
private final class MonitorDatabase {
    let db: OpaquePointer
    lazy var activity = ActivityReader(db: db)
    let files: [URL]
    let identity: [NSNumber?]
    private(set) var supportsDelta = false
    private(set) var tokenSQL = "NULL"
    private(set) var rolloutSQL = "NULL"
    private(set) var revisionColumn = "rollout_ordinal"

    static func identities(_ files: [URL]) -> [NSNumber?] {
        files.map { (try? FileManager.default.attributesOfItem(atPath: $0.path))?[.systemFileNumber] as? NSNumber }
    }

    init(_ files: [URL]) throws {
        self.files = files
        identity = Self.identities(files)
        var connection: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX
        let rc = sqlite3_open_v2(files[0].path, &connection, flags, nil)
        guard rc == SQLITE_OK, let ptr = connection else {
            sqlite3_close(connection)
            throw StoreError(tr("Could not open the Codex history database in read-only mode. Check file permissions.", "无法只读打开 Codex 历史数据库，请检查本机文件的读取权限。"))
        }
        db = ptr
        sqlite3_busy_timeout(db, 350)
        try rows("PRAGMA query_only = ON") { _ in }
        try rows("PRAGMA trusted_schema = OFF") { _ in }
        try rows("ATTACH DATABASE ? AS s", files[1].absoluteString + "?mode=ro") { _ in }
        // Updated ordinals also notice edits to an earlier item, e.g. a finished tool call.
        try rows("PRAGMA main.table_info(thread_items)") { stmt in
            if let name = sqlite3_column_text(stmt, 1), String(cString: name) == "updated_at_ordinal" {
                revisionColumn = "updated_at_ordinal"
            }
        }
        try rows("PRAGMA s.table_info(threads)") { stmt in
            guard let raw = sqlite3_column_text(stmt, 1) else { return }
            switch String(cString: raw) {
            case "tokens_used": tokenSQL = "t.tokens_used"
            case "rollout_path": rolloutSQL = "t.rollout_path"
            default: break
            }
        }
        try rows("SELECT 1 FROM s.sqlite_master WHERE type='index' AND name='idx_threads_updated_at_ms'") { _ in
            supportsDelta = true
        }
        guard sqlite3_db_readonly(db, "main") == 1, sqlite3_db_readonly(db, "s") == 1 else {
            throw StoreError(tr("Could not verify read-only access to the database.", "无法确认数据库为只读模式。"))
        }
    }

    deinit { sqlite3_close_v2(db) }

    // Compare only values from this same open connection, across commits.
    func versions() throws -> [Int64] {
        var versions: [Int64] = []
        for key in ["main", "s"] {
            try rows("PRAGMA \(key).data_version") { versions.append(sqlite3_column_int64($0, 0)) }
        }
        return versions
    }

    func rows(_ sql: String, _ argument: String? = nil, turn: String? = nil, _ read: (OpaquePointer) -> Void) throws {
        var p: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &p, nil) == SQLITE_OK, let stmt = p else {
            throw dbError()
        }
        defer { sqlite3_finalize(stmt) }
        for (i, parameter) in [argument, turn].enumerated() {
            guard let value = parameter else { continue }
            guard sqlite3_bind_text(stmt, Int32(i + 1), value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK else {
                throw dbError()
            }
        }
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW: read(stmt)
            case SQLITE_DONE: return
            default: throw dbError()
            }
        }
    }

    private func dbError() -> StoreError {
        switch sqlite3_errcode(db) {
        case SQLITE_BUSY, SQLITE_LOCKED: return StoreError(tr("The Codex database is busy. Agent Tree will retry shortly.", "Codex 数据库繁忙，稍后会自动重试。"))
        case SQLITE_CANTOPEN, SQLITE_READONLY, SQLITE_PERM:
            return StoreError(tr("Could not read the Codex database. Check file permissions.", "无法读取 Codex 数据库，请检查文件权限。"))
        default: return StoreError(tr("Could not read the Codex database schema (SQLite \(sqlite3_errcode(db))).", "无法读取 Codex 数据结构（SQLite \(sqlite3_errcode(db))）。"))
        }
    }
}

private struct MonitorThread: Equatable {
    var id: String
    var parent: String?
    var name: String
    var path: String
    var cwd: String
    var project: String
    var archived: Bool
    var model: String
    var effort: String
    var created: Int64
    var turn: String?
    var status: String
    var started: Int64
    var updated: Int64
    var ended: Int64?
    var duration: Int64?
    var revision: Int64?
    var tokens: Int64?
    var rollout: String
}

private struct SessionTree: Equatable {
    var root: MonitorThread
    var members: [MonitorThread]
    var maxDepth: Int
    var active: Int
    var updated: Int64

    var summary: [String: Any] {
        ["id": root.id, "title": root.name, "project": root.project, "cwd": root.cwd,
         "archived": root.archived, "updatedAt": updated, "startedAt": root.started,
         "status": root.status, "active": active, "count": members.count - 1, "depth": maxDepth]
    }
}

private struct CachedActivity {
    let row: MonitorThread
    let fields: [String: Any]
}

private struct ToolCounts {
    let turn: String
    let turns: Int
    let calls: Int
    let ordinal: Int64
}

/// Used from the host's serial queue only. All timestamps sent to the view are Unix milliseconds.
final class MonitorStore {
    private let home: URL
    private var connection: MonitorDatabase?
    private(set) var snapshotRevision = 0
    private(set) var detailRevision = 0
    private var versions: [Int64] = []
    private var summaries: [[String:Any]] = []
    private var records: [String: MonitorThread] = [:]
    private var activeIDs: [String] = []
    private var staleDeadline = Int64.max
    private var lastFull: Int64 = 0
    private var lastPoll: Int64 = 0
    private var counts = [String:ToolCounts]()
    private var forest: [String: SessionTree] = [:]
    private var lastRead: TimeInterval = -.infinity
    private var lastFileCheck: TimeInterval = -.infinity
    private var activityCache: [String: CachedActivity] = [:]
    private var selectedID: String?
    private let usage = UsageReader()

    init(home: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true)) {
        self.home = home
    }

    private func databaseFiles() throws -> [URL] {
        let entries: [URL]
        do {
            entries = try FileManager.default.contentsOfDirectory(at: home, includingPropertiesForKeys: nil)
        } catch {
            throw StoreError(tr("Could not read the local Codex folder. Create a local Codex session and check folder permissions.", "无法读取本机 Codex 目录。请确认已使用 Codex 创建本地会话，且允许本应用读取该目录。"))
        }
        func newest(_ name: String) throws -> URL {
            let matches = entries.compactMap { file -> (Int, URL)? in
                guard file.pathExtension == "sqlite" else { return nil }
                let stem = file.deletingPathExtension().lastPathComponent
                guard stem.hasPrefix(name + "_"), let version = Int(stem.dropFirst(name.count + 1)) else { return nil }
                return (version, file)
            }
            guard let url = matches.max(by: { $0.0 < $1.0 })?.1 else {
                throw StoreError(tr("No \(name) database found. Create a local Codex session first.", "未找到 \(name) 数据库。请先在本机 Codex 中创建会话。"))
            }
            return url
        }
        return try [newest("thread_history"), newest("state")]
    }

    private func refresh(now: Int64) throws -> MonitorDatabase {
        let uptime = ProcessInfo.processInfo.systemUptime
        if connection == nil || uptime - lastFileCheck > 10 {
            let files = try databaseFiles()
            if connection?.files != files || connection?.identity != MonitorDatabase.identities(files) {
                connection = try MonitorDatabase(files)
                lastRead = -.infinity
                activityCache.removeAll()
                counts.removeAll()
                usage.clear()
                versions = []
                selectedID = nil
                lastFull = 0
            }
            lastFileCheck = uptime
        }
        guard let db = connection else { throw StoreError(tr("The Codex database connection is unavailable.", "Codex 数据库连接不可用。")) }
        // With no new commit a poll costs two tiny PRAGMAs, not a database scan.
        // A delta can be the last write before the app goes idle. Finish the
        // associated metadata reconciliation even without a subsequent commit.
        let reconcile = lastPoll > lastFull && now - lastFull >= 30_000
        let deadline = now >= staleDeadline || now < lastPoll || reconcile
        if uptime - lastRead > 0.3 || deadline {
            do {
                let fresh = try db.versions()
                if versions != fresh || deadline {
                    // Appends always touch an active or recently updated thread. Reconcile
                    // infrequent metadata-only changes too, without assuming this for old schemas.
                    let delta = db.supportsDelta && lastFull != 0 && now >= lastPoll && now - lastFull < 30_000
                    let next = try load(db, now: now, delta: delta)
                    if !delta { lastFull = now }
                    if next != forest || versions.isEmpty {
                        let sorted = next.values.sorted {
                            $0.updated == $1.updated ? $0.root.id < $1.root.id : $0.updated > $1.updated
                        }
                        // A new tool invocation can change the selected session's details
                        // without changing what the sidebar displays.
                        if versions.isEmpty || next.count != forest.count || sorted.contains(where: { tree in
                            guard let old = forest[tree.root.id] else { return true }
                            let a = tree.root, b = old.root
                            return tree.updated != old.updated || tree.active != old.active ||
                                tree.members.count != old.members.count || tree.maxDepth != old.maxDepth ||
                                a.status != b.status || a.started != b.started || a.archived != b.archived ||
                                a.name != b.name || a.project != b.project || a.cwd != b.cwd
                        }) {
                            summaries = sorted.map { $0.summary }
                            snapshotRevision &+= 1
                        }
                        forest = next
                    }
                    versions = fresh
                    lastPoll = now
                }
                lastRead = ProcessInfo.processInfo.systemUptime
            } catch {
                connection = nil
                throw error
            }
        }
        return db
    }

    func snapshot() throws -> [String: Any] {
        let now = Self.now()
        _ = try refresh(now: now)
        return ["sessions": summaries, "now": now]
    }

    // Once a turn starts its historical calls are immutable. Count only the
    // appended suffix on later reads of that turn. Always reset for a new turn.
    private func toolCounts(_ row: MonitorThread, _ db: MonitorDatabase) throws -> ToolCounts? {
        guard let turn = row.turn else { return nil }
        let types = "('commandExecution','fileChange','mcpToolCall','imageView','imageGeneration','webSearch','dynamicToolCall')"
        var result: ToolCounts?
        if let old = counts[row.id], old.turn == turn {
            try db.rows("""
                SELECT max(rollout_ordinal), sum(item_type IN \(types))
                FROM thread_items WHERE thread_id=? AND turn_id=? AND rollout_ordinal > \(old.ordinal)
                """, row.id, turn: turn) { s in
                let last = sqlite3_column_type(s, 0) == SQLITE_NULL ? old.ordinal : sqlite3_column_int64(s, 0)
                result = ToolCounts(turn: turn, turns: old.turns,
                                    calls: old.calls + Int(sqlite3_column_int64(s, 1)), ordinal: last)
            }
        } else {
            try db.rows("""
                SELECT count(*), coalesce(sum((SELECT count(*) FROM thread_items i
                    WHERE i.thread_id=u.thread_id AND i.turn_id=u.turn_id AND i.item_type IN \(types))),0),
                    coalesce((SELECT max(rollout_ordinal) FROM thread_items WHERE thread_id=?1 AND turn_id=?2),-1)
                FROM thread_turns u WHERE u.thread_id=?1 AND u.started_at >= \(row.created / 1000)
                """, row.id, turn: turn) { s in
                result = ToolCounts(turn: turn, turns: Int(sqlite3_column_int64(s, 0)),
                                    calls: Int(sqlite3_column_int64(s, 1)), ordinal: sqlite3_column_int64(s, 2))
            }
        }
        counts[row.id] = result
        return result
    }

    func detail(id: String) throws -> [String: Any] {
        let now = Self.now()
        let db = try refresh(now: now)
        guard let session = forest[id] else { throw StoreError(tr("Session not found. Refresh the session list.", "未找到此会话，请刷新会话列表。")) }
        var changed = selectedID != id || activityCache.count != session.members.count
        if selectedID != id {
            activityCache.removeAll()
            counts.removeAll()
            usage.clear()
            selectedID = id
        }
        let nodes: [[String: Any]] = try session.members.map { row in
            let previous = activityCache[row.id]
            let metrics = row.turn == nil ? [:] : usage.read(
                id: row.id, home: home, path: row.rollout, tokens: row.tokens,
                created: row.created, now: now, active: row.status == "inProgress")
            if let cached = previous, cached.row == row, !usage.changedIDs.contains(row.id) {
                return cached.fields
            }
            changed = true
            var result: [String: Any]
            if let old = previous, old.row.turn == row.turn, old.row.status == row.status,
               old.row.updated == row.updated, old.row.revision == row.revision, old.row.path == row.path {
                result = old.fields
                for key in UsageReader.keys { result[key] = nil }
            } else {
                var firstMessage = ""
                if row.parent == nil {
                    try db.rows("SELECT substr(first_user_message,1,2800) FROM s.threads WHERE id = ?", id) {
                        firstMessage = Self.text($0, 0)
                    }
                }
                result = db.activity.read(threadID: row.id, turnID: row.turn,
                                             firstMessage: firstMessage, path: row.path)
                if let total = try toolCounts(row, db) {
                    result["turns"] = total.turns
                    result["calls"] = total.calls
                } else {
                    result["turns"] = 0
                    result["calls"] = 0
                }
            }
            result["id"] = row.id
            result["parentId"] = row.parent as Any? ?? NSNull()
            result["name"] = row.name
            result["path"] = row.path
            result["model"] = row.model
            result["effort"] = row.effort
            result["status"] = row.status
            result["startedAt"] = row.started
            result["createdAt"] = row.created
            result["updatedAt"] = row.updated
            result["endedAt"] = row.ended as Any? ?? NSNull()
            result["durationMs"] = row.duration as Any? ?? NSNull()
            result.merge(metrics) { _, new in new }
            activityCache[row.id] = CachedActivity(row: row, fields: result)
            return result
        }
        usage.changedIDs.removeAll(keepingCapacity: true)
        if changed {
            detailRevision &+= 1
            if activityCache.count > nodes.count {
                let kept = Set(session.members.map(\.id))
                activityCache = activityCache.filter { kept.contains($0.key) }
                counts = counts.filter { kept.contains($0.key) }
            }
        }
        return ["id": id, "nodes": nodes, "now": now]
    }

    private static func now() -> Int64 { Int64(Date().timeIntervalSince1970 * 1_000) }

    private static func text(_ stmt: OpaquePointer, _ i: Int32) -> String {
        sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? ""
    }

    private static func latest(_ db: MonitorDatabase) -> String {
        """
        SELECT t.id, e.parent_thread_id, t.source, t.name, t.agent_nickname, t.agent_path,
               t.cwd, t.archived, t.model, t.reasoning_effort,
               coalesce(t.created_at_ms, t.created_at * 1000),
               u.turn_id, u.status, u.started_at * 1000, u.completed_at * 1000, u.duration_ms,
               CASE WHEN u.status='inProgress' THEN (
                   SELECT max(i.created_at_ms, coalesce(i.started_at_ms,0), coalesce(i.completed_at_ms,0))
                   FROM thread_items i WHERE i.thread_id=t.id AND i.turn_id=u.turn_id
                   ORDER BY i.rollout_ordinal DESC LIMIT 1
               ) END,
               CASE WHEN t.name IS NULL OR t.name='' THEN
                   substr(coalesce(nullif(t.title,''),nullif(t.preview,''),t.first_user_message),1,2800)
               END,
               CASE WHEN u.status='inProgress' THEN (
                   SELECT max(i.\(db.revisionColumn)) FROM thread_items i
                   WHERE i.thread_id=t.id AND i.turn_id=u.turn_id
               ) END, \(db.tokenSQL), \(db.rolloutSQL)
        FROM s.threads t
        LEFT JOIN s.thread_spawn_edges e ON e.child_thread_id=t.id
        LEFT JOIN thread_turns u ON u.rowid = (
            SELECT v.rowid FROM thread_turns v WHERE v.thread_id=t.id
            ORDER BY v.rollout_ordinal DESC LIMIT 1
        )
        WHERE (t.source IN ('vscode','cli','exec','appServer','{"custom":"chatgpt"}','{"custom":"atlas"}')
           OR t.source LIKE '%"thread_spawn"%'
           OR e.child_thread_id IS NOT NULL)
        """
    }

    private func load(_ db: MonitorDatabase, now: Int64, delta: Bool) throws -> [String: SessionTree] {
        var projects: [String: String] = [:]
        try? db.rows("SELECT r.path,p.name FROM s.project_roots r JOIN s.projects p ON r.project_id=p.id WHERE r.position=0") { stmt in
            projects[Self.text(stmt, 0)] = Self.text(stmt, 1)
        }
        var sql = Self.latest(db)
        var bindings: String?
        if delta {
            let since = lastPoll - 3_000
            sql += """

                AND t.id IN (
                    SELECT id FROM s.threads WHERE updated_at_ms >= \(since)
                    UNION ALL SELECT value FROM json_each(?)
                )
                """
            bindings = String(decoding: try JSONEncoder().encode(activeIDs), as: UTF8.self)
        } else {
            records.removeAll(keepingCapacity: true)
        }
        var changed = !delta
        try db.rows(sql, bindings) { stmt in
            func string(_ i: Int32) -> String { Self.text(stmt, i) }
            func int(_ i: Int32) -> Int64? {
                sqlite3_column_type(stmt, i) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, i)
            }
            let id = string(0)
            let source = string(2)
            var parent = string(1)
            if parent.isEmpty && source.contains("\"thread_spawn\"") {
                // Older stores may retain the spawn metadata without an edge row.
                guard let obj = try? JSONSerialization.jsonObject(with: Data(source.utf8)) as? [String: Any],
                      let subagent = obj["subagent"] as? [String: Any],
                      let spawn = subagent["thread_spawn"] as? [String: Any],
                      let recorded = spawn["parent_thread_id"] as? String, !recorded.isEmpty else { return }
                parent = recorded
            }
            let isRoot = parent.isEmpty
            let path = isRoot ? "/root" : string(5)
            var name = string(isRoot ? 3 : 4).trimmingCharacters(in: .whitespacesAndNewlines)
            if isRoot && name.isEmpty {
                let sourceTitle = string(17).trimmingCharacters(in: .whitespacesAndNewlines)
                if !sourceTitle.isEmpty {
                    name = ActivityReader.clean(sourceTitle, limit: 100)
                    if name.isEmpty { name = tr("Untitled session", "未命名会话") }
                }
            } else if name.isEmpty {
                name = path.split(separator: "/").last.map(String.init) ?? "Agent"
            }
            let cwd = isRoot ? string(6) : ""
            let project = projects[cwd] ?? cwd.split(separator: "/").last.map(String.init) ?? ""
            let created = int(10) ?? 0
            // Forked history can include turns which predate the new thread.
            let inherited = (int(13) ?? created) + 1_999 < created
            let started = inherited ? created : (int(13) ?? created)
            let ended = inherited ? nil : int(14)
            let updated = max(started, created, ended ?? 0, inherited ? 0 : int(16) ?? 0)
            var status = inherited ? "unknown" : string(12)
            if !["inProgress","completed","failed","interrupted"].contains(status) { status = "unknown" }
            if status == "inProgress" && now - updated > 15 * 60_000 { status = "stale" }
            let duration = inherited ? nil : (int(15) ?? ended.map { max(0, $0 - started) })
            let turn = inherited || string(11).isEmpty ? nil : string(11)
            let row = MonitorThread(id: id, parent: isRoot ? nil : parent, name: name, path: path,
                                    cwd: cwd, project: project, archived: int(7) != 0, model: string(8),
                                    effort: string(9), created: created, turn: turn, status: status,
                                    started: started, updated: updated, ended: ended, duration: duration, revision: int(18),
                                    tokens: int(19), rollout: string(20))
            if records[id] != row {
                records[id] = row
                changed = true
            }
        }
        if !changed { return forest }
        activeIDs.removeAll(keepingCapacity: true)
        staleDeadline = .max
        var roots = [MonitorThread]()
        var children: [String: [MonitorThread]] = [:]
        for row in records.values {
            if let parent = row.parent { children[parent, default: []].append(row) }
            else { roots.append(row) }
            if row.status == "inProgress" {
                staleDeadline = min(staleDeadline, row.updated + 15 * 60_000 + 1)
                activeIDs.append(row.id)
            } else if row.status == "stale" || row.status == "unknown" {
                activeIDs.append(row.id)
            }
        }
        var trees: [String: SessionTree] = [:]
        for root in roots where !root.name.isEmpty || children[root.id] != nil {
            var session = SessionTree(root: root, members: [], maxDepth: 0, active: 0, updated: root.updated)
            var stack = [(root, 0)]
            var visited = Set<String>()
            while let (node, depth) = stack.popLast() {
                guard visited.insert(node.id).inserted else { continue }
                session.members.append(node)
                session.maxDepth = max(depth, session.maxDepth)
                session.updated = max(session.updated, node.updated)
                if depth > 0 && node.status == "inProgress" { session.active += 1 }
                if let direct = children[node.id] {
                    for next in direct.sorted(by: { ($0.created, $0.id) > ($1.created, $1.id) }) {
                        stack.append((next, depth + 1))
                    }
                }
            }
            trees[root.id] = session
        }
        return trees
    }
}
