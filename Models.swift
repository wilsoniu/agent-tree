import SwiftUI
import AppKit
struct AgentEvent:Decodable,Hashable {let time:Int,kind:String,text:String}
struct Agent:Identifiable,Decodable,Hashable {
    let id,name,model,effort,path,status,task,activity:String
    let parentId:String?
    let startedAt,createdAt,updatedAt:Int
    let endedAt,durationMs,total,input,output,cached,reasoning,context,window,calls,turns:Int?
    let rate:Double?
    let events:[AgentEvent]
    var title:String {parentId == nil ? tr("Main agent", "主 Agent") : name}
    var state: String {
        switch status {
        case "inProgress": return tr("Running", "运行中")
        case "completed": return tr("Done", "完成")
        case "failed": return tr("Failed", "失败")
        case "stale": return tr("Stale", "待确认")
        case "interrupted": return tr("Interrupted", "中断")
        default: return tr("Unknown", "未知")
        }
    }
    var tint:Color { AgentColor.adaptive(status) }
    var stateGlyph:String {
        switch status {
        case "inProgress": return "waveform.path.ecg"
        case "completed": return "checkmark.circle.fill"
        case "failed": return "exclamationmark.octagon.fill"
        case "interrupted": return "pause.circle.fill"
        default: return "questionmark.circle.fill"
        }
    }
    func open(){openThread(id)}
    var role:String {parentId == nil ? model:String(path.split(separator:"/").last ?? "")}
    func duration(_ now:Date)->String {
        guard let ms=durationMs ?? (status=="inProgress" && startedAt>0 ? Int(now.timeIntervalSince1970*1000)-startedAt:nil) else{return "—"}
        let s=max(0,ms/1000)
        return s>=3600 ? String(format:"%d:%02d:%02d",s/3600,s/60%60,s%60) : String(format:"%02d:%02d",s/60,s%60)
    }
}
func openThread(_ id:String){if UUID(uuidString:id) != nil,let url=URL(string:"codex://threads/"+id){NSWorkspace.shared.open(url)}}
func amount(_ value:Int?)->String {guard let v=value else{return "—"};return v>=1000000 ? String(format:"%.2fM",Double(v)/1e6):v>=1000 ? String(format:"%.1fk",Double(v)/1e3):String(v)}
struct Session:Identifiable,Decodable,Hashable {
    let id,title,project,cwd,status:String
    let archived:Bool
    let active,count,depth,updatedAt:Int
    var live:Bool {status=="inProgress" || active>0}
}
struct Snapshot:Decodable { let sessions:[Session] }
struct Detail:Decodable { let nodes:[Agent] }
