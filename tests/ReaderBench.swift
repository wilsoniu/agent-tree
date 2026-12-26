import Foundation
import SQLite3

// Decode the same payload in both builds, without importing SwiftUI.
private struct Session: Decodable {
    let id,title,project,cwd,status:String
    let archived:Bool
    let active,count,depth,updatedAt:Int
}
private struct AgentEvent:Decodable { let time:Int,kind:String,text:String }
private struct Agent:Decodable {
    let id,name,model,effort,path,status,task,activity:String
    let parentId:String?
    let startedAt,createdAt,updatedAt:Int
    let endedAt,durationMs,total,input,output,cached,reasoning,context,window,calls,turns:Int?
    let rate:Double?
    let events:[AgentEvent]
}
private struct Snapshot: Decodable { let sessions:[Session] }
private struct Detail: Decodable { let nodes:[Agent] }

// Reader queue only. No AppKit objects, rendering, fixture writes or timer sleeps in samples.
@main struct ReaderBench {
    static func cpu() -> UInt64 { clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) }

    static func main() throws {
        let dir = URL(fileURLWithPath: CommandLine.arguments[1])
        var writer: OpaquePointer?
        precondition(sqlite3_open_v2(dir.appendingPathComponent("thread_history_1.sqlite").path,
                                      &writer, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK)
        defer { sqlite3_close(writer) }
        var store = MonitorStore(home: dir)
        var summaries = [Session](), agents = [Agent]()
        var lastList = -1, lastDetail = -1
        print("240 sessions, 48 children (16 active). Median CPU ms: store / reader incl. model decoding")
        for mode in ["cold", "unchanged", "one-row", "immediate-reread"] {
            var db = [Double](), total = [Double]()
            for i in 1...7 {
                if mode == "unchanged" || mode == "one-row" {
                    Thread.sleep(forTimeInterval: 0.62) // exceed both versions' poll gates
                }
                if mode == "one-row" {
                    let sql = """
                    UPDATE thread_items SET item_json='{"text":"Changed \(i)"}',
                       updated_at_ordinal=16+\(i), created_at_ms=created_at_ms+1
                    WHERE thread_id='240' AND turn_id='240' AND rollout_ordinal=16;
                    """
                    precondition(sqlite3_exec(writer, sql, nil, nil, nil) == SQLITE_OK)
                    precondition(sqlite3_changes(writer) == 1)
                }
                let t0 = cpu()
                if mode == "cold" {
                    store = MonitorStore(home: dir)
                    lastList = -1; lastDetail = -1
                }
                let snapshot = try store.snapshot()
                let detail = try store.detail(id: "0")
                let t1 = cpu()
                #if REVISIONS
                let listVersion = store.snapshotRevision, detailVersion = store.detailRevision
                #else
                let listVersion = lastList + 1, detailVersion = lastDetail + 1
                #endif
                let decoder = JSONDecoder()
                if lastList != listVersion {
                    summaries = try decoder.decode(Snapshot.self, from: JSONSerialization.data(withJSONObject: snapshot)).sessions
                    lastList = listVersion
                }
                if lastDetail != detailVersion {
                    agents = try decoder.decode(Detail.self, from: JSONSerialization.data(withJSONObject: detail)).nodes
                    lastDetail = detailVersion
                }
                let t2 = cpu()
                precondition(summaries.count == 240 && summaries.first(where: {$0.id=="0"})?.active == 16)
                precondition(agents.count == 49)
                if mode == "one-row" {
                    precondition(agents.first(where: {$0.id=="240"})?.events.first?.text == "Changed \(i)")
                }
                db.append(Double(t1-t0)/1e6)
                total.append(Double(t2-t0)/1e6)
            }
            print(mode, String(format:"%.3f / %.3f",db.sorted()[3],total.sorted()[3]))
            fflush(stdout)
        }
    }
}
