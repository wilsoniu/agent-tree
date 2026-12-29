import SwiftUI
import AppKit
import Combine

// Only the tiny zoom button subscribes to camera changes.
private struct ZoomButton: View {
    let stream:CurrentValueSubject<Int,Never>
    let action:()->Void
    @State private var percent=100
    var body:some View {
        Button(action:action) {
            Text(String(percent)+"%").font(.system(size:11, weight:.medium, design:.monospaced))
                .frame(minWidth:38)
        }.help(tr("Actual Size  ⌘9", "实际大小  ⌘9")).onReceive(stream.removeDuplicates()){percent=$0}
    }
}

private final class DashboardData {
    private var store=MonitorStore(home:CodexPaths.home)
    private var loadedLanguage = tr("en", "zh")
    let decoder=JSONDecoder()
    var lastList = -1
    var lastDetail = -1
    var sessions=[Session]()
    var nodes=[Agent]()
    func load(_ requested:String?) throws -> ([Session],String?,[Agent]) {
        // Session fallbacks and activity summaries are cached in the selected language.
        let language = tr("en", "zh")
        if loadedLanguage != language {
            store = MonitorStore(home: CodexPaths.home)
            lastList = -1
            lastDetail = -1
            loadedLanguage = language
        }
        let snapshot=try store.snapshot()
        if lastList != store.snapshotRevision {
            sessions=try decoder.decode(Snapshot.self, from:JSONSerialization.data(withJSONObject:snapshot)).sessions
            lastList=store.snapshotRevision
        }
        let chosen=sessions.first(where:{$0.id==requested}) ?? sessions.filter{!$0.archived && $0.live}.max(by:{$0.active<$1.active}) ?? sessions.first(where:{!$0.archived}) ?? sessions.first
        guard let id=chosen?.id else{nodes=[];lastDetail = -1;return (sessions,nil,[])}
        let detail=try store.detail(id:id)
        if lastDetail != store.detailRevision || nodes.first?.id != id {
            nodes=try decoder.decode(Detail.self,from:JSONSerialization.data(withJSONObject:detail)).nodes
            lastDetail=store.detailRevision
        }
        return (sessions,id,nodes)
    }
}

final class Feed:ObservableObject {
    @Published var sessions:[Session]=[]
    @Published var nodes:[Agent]=[]
    @Published var selection:String?
    @Published var error=""
    @Published var paused=false
    private let queue=DispatchQueue(label:"AgentTree.reader",qos:.userInitiated)
    private let data=DashboardData()
    let scale=CurrentValueSubject<Int,Never>(100)
    private var pending=false
    @Published private(set) var loaded=false
    func read(){
        guard !pending else{return}
        pending=true
        let requested=selection
        queue.async { [self] in
            do {
                let (all,id,result)=try data.load(requested)
                DispatchQueue.main.async { [self] in
                    pending=false
                    guard selection==requested else{read();return}
                    if !loaded{loaded=true}
                    if sessions != all{sessions=all}
                    if selection != id{selection=id}
                    if nodes != result{nodes=result}
                    if !error.isEmpty{error=""}
                }
            } catch {
                let msg=error.localizedDescription
                DispatchQueue.main.async {self.pending=false; self.error=msg}
            }
        }
    }
}
struct Dashboard:View {
    @StateObject private var feed=Feed()
    @StateObject private var setup=SetupSession()
    @AppStorage("welcomeCompletedV2") private var didWelcome=false
    @State private var showingWelcome=false
    private func openWelcome(){
        setup.refresh()
        showingWelcome=true
    }
    @State private var query = ""
    @State private var find = ""
    @State private var filter = 0
    @State private var selected:String?
    @State private var folded=Set<String>()
    @State private var fit = 0
    @State private var zoom = 0
    @State private var actual = 0
    @State private var match = 0
    @Environment(\.scenePhase) private var phase

    @State private var columns=NavigationSplitViewVisibility.all
    @AppStorage("appLanguage") private var language = "auto"
    @AppStorage("agentTable") private var table=false
    @AppStorage("agentAppearance") private var theme=0
    @FocusState private var searching:Bool
    private let timer=Timer.publish(every:2.5,on:.main,in:.common).autoconnect()
    private var current:Session?{feed.sessions.first{$0.id==feed.selection}}
    private var members:[Agent]{feed.nodes.first?.id==feed.selection ? feed.nodes:[]}
    private func group(_ a:Agent)->Int{a.status=="inProgress" ? 1:a.status=="completed" ? 2:3}
    private func matches(_ n:Agent)->Bool {
        if filter != 0 && (n.parentId == nil || group(n) != filter) {return false}
        if find.isEmpty {return true}
        return [n.title,n.path,n.task,n.activity,n.model,n.id].contains{$0.localizedCaseInsensitiveContains(find)}
    }
    private var hits:[Agent]{find.isEmpty ? []:members.filter(matches)}
    private var visible:[Agent]{
        let all=members
        if filter==0 && find.isEmpty && (folded.isEmpty || table){return all}
        let index=Dictionary(uniqueKeysWithValues:all.map{($0.id,$0)})
        var keep=Set<String>()
        for n in all where matches(n){
            var p:Agent?=n
            while let v=p,keep.insert(v.id).inserted {p=v.parentId.flatMap{index[$0]}}
        }
        guard !table && !folded.isEmpty && find.isEmpty else{return all.filter{keep.contains($0.id)}}
        var hidden=Set<String>()
        return all.filter{ n in
            if let p=n.parentId,folded.contains(p) || hidden.contains(p){hidden.insert(n.id);return false}
            return keep.contains(n.id)
        }
    }
    var body:some View {
        NavigationSplitView(columnVisibility:$columns) {
            Sidebar(sessions:feed.sessions,selection:$feed.selection,query:$query,paused:$feed.paused,refresh:{feed.read()})
                .navigationSplitViewColumnWidth(min:202,ideal:242,max:350)
        } detail:{
            VStack(spacing:0){
                strip
                Divider()
                content
                if !feed.error.isEmpty {Text(feed.error).foregroundStyle(.orange).padding(5)}
            }
            .navigationTitle(current?.title ?? "Agent Tree")
            .navigationSubtitle(current?.project ?? "")
            .toolbar{controls}
            .inspector(isPresented:Binding(get:{selected != nil},set:{if !$0 {selected=nil}})){
                if let a=members.first(where:{$0.id==selected}){
                    Inspector(n:a,all:members,close:{selected=nil},select:{selected=$0})
                        .inspectorColumnWidth(min:295,ideal:315,max:460)
                }
            }
        }
        // Rebuild native labels without dismissing the guide or resetting its draft.
        .id(language)
        .frame(minWidth:940,minHeight:570)
        .preferredColorScheme(theme==0 ? nil:theme==2 ? .dark:.light)
        .sheet(isPresented:$showingWelcome,onDismiss:{didWelcome=true}){
            Welcome(session:setup,close:{didWelcome=true;showingWelcome=false})
        }
        .onAppear{
            guard !CommandLine.arguments.contains("--check-ui") else{return}
            if !didWelcome {openWelcome()} else {setup.refresh()}
            feed.read()
        }
        .onReceive(timer){_ in if !feed.paused && phase != .background {feed.read()}}
        .onChange(of:language) { feed.read() }
        .onChange(of:phase){_,p in if p == .active && !feed.paused{feed.read()}}
        .onChange(of:find){_,_ in match=0}
        .onChange(of:feed.selection){_,id in
            selected=nil;folded=[];filter=0;find=""
            if feed.nodes.first?.id != id{feed.read()}
        }
        .onChange(of:feed.paused){_,p in if !p{feed.read()}}
        .onReceive(NotificationCenter.default.publisher(for:Notification.Name("agentCommand"))){e in
            switch e.object as? String {
            case "guide":openWelcome()
            case "find":searching=true
            case "sessions":columns = .all;DispatchQueue.main.asyncAfter(deadline:.now()+0.2){NotificationCenter.default.post(name:Notification.Name("sessionSearch"),object:nil)}
            case "fit":fit+=1
            case "actual":actual+=1
            case "plus":zoom+=1
            case "minus":zoom-=1
            case "map":table=false
            case "list":table=true
            case "refresh":feed.read()
            default:break
            }
        }
    }
    @ViewBuilder private var content:some View{
        let rows=visible
        let result=hits
        let target=result.isEmpty ? nil : result[match % result.count].id
        ZStack{
            if !members.isEmpty{
                Graph(nodes:rows,enabled:!table && !rows.isEmpty,selected:selected,inspect:{ selected = $0.isEmpty ? nil:$0 },folded:$folded,fit:fit,zoom:zoom,actual:actual,percent:{feed.scale.send($0)},focusID:target,allNodes:members)
                    .id(feed.selection).opacity(table || rows.isEmpty ? 0:1).allowsHitTesting(!table && !rows.isEmpty)
            }
            if members.isEmpty {
                if feed.error.isEmpty && (feed.selection != nil || !feed.loaded) {ProgressView()}
                else {
                    ContentUnavailableView {
                        Label(tr("No local sessions yet", "还没有本机会话"),systemImage:"rectangle.stack")
                    } description: {
                        Text(tr("Start a task in Codex on this Mac, then refresh. The guide includes a sample task.", "先在本机 Codex 发送任务，再回到这里刷新。使用指南里有一条可以直接试跑的示例。"))
                    } actions: {
                        Button(tr("Open Guide", "使用指南")){openWelcome()}
                        Button(tr("Refresh", "刷新")){feed.read()}
                    }
                }
            } else if rows.isEmpty {
                ContentUnavailableView.search(text:find)
            } else if table {
                AgentTable(nodes:rows,select:{selected=$0},folded:$folded,searching:!find.isEmpty)
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity).clipped()
    }
    @ToolbarContentBuilder private var controls:some ToolbarContent{
        ToolbarItem{
            Picker(tr("View", "视图"),selection:$table){
                Image(systemName:"point.3.connected.trianglepath.dotted").tag(false).help(tr("Agent Graph", "关系图"))
                Image(systemName:"tablecells").tag(true).help(tr("Metrics Table", "指标表"))
            }.pickerStyle(.segmented).labelsHidden().fixedSize()
        }
        ToolbarItemGroup{
            if !table{
                Button{zoom-=1}label:{Image(systemName:"minus.magnifyingglass")}.help(tr("Zoom Out", "缩小"))
                ZoomButton(stream:feed.scale){actual+=1}
                Button{fit+=1}label:{Image(systemName:"arrow.up.left.and.arrow.down.right")}.help(tr("Fit Graph  ⌘0", "显示整张图  ⌘0"))
                Button{zoom+=1}label:{Image(systemName:"plus.magnifyingglass")}.help(tr("Zoom In", "放大"))
            }
        }
        ToolbarItem{
            Menu{
                Button(tr("Guide and Parallel Settings", "使用指南与并行设置"),systemImage:"book.pages"){openWelcome()}
                Divider()
                Button(tr("Open Main Session in Codex", "在 Codex 中打开主会话"),systemImage:"arrow.up.forward.app"){if let id=feed.selection{openThread(id)}}
                Button(tr("Main Session Details", "主会话详情"),systemImage:"info.circle"){selected=feed.selection}
                Divider()
                Picker(tr("Language", "语言"), selection: $language) {
                    Text(tr("Automatic", "跟随系统")).tag("auto")
                    Text(verbatim:"English").tag("en")
                    Text(verbatim:"简体中文").tag("zh")
                }
                Picker(tr("Appearance", "外观"),selection:$theme){Text(tr("System", "跟随系统")).tag(0);Text(tr("Light", "浅色")).tag(1);Text(tr("Dark", "深色")).tag(2)}
            }label:{Image(systemName:"ellipsis")}
        }
    }
    private var strip:some View{
        let all=members
        let subs=all.filter{$0.parentId != nil}
        let totals=all.compactMap(\.total)
        let filters = [tr("All", "全部"), tr("Running", "运行"), tr("Done", "完成"), tr("Other", "其他")]
        let rates=all.filter{$0.status=="inProgress"}.compactMap(\.rate)
        return HStack(spacing:8){
            ForEach(0..<4,id:\.self){i in
                let count=i==0 ? subs.count:subs.filter{group($0)==i}.count
                if count>0 || i<2 || filter==i{
                    Button{filter=filter==i ? 0:i;folded=[]}label:{
                        HStack(spacing:4){
                            if i>0{Circle().fill(AgentColor.adaptive(i==1 ? "inProgress" : i==2 ? "completed" : "interrupted")).frame(width:6,height:6)}
                            Text(filters[i])
                            Text(String(count)).monospacedDigit().bold()
                        }.padding(.horizontal,6).frame(height:22)
                         .background(filter==i ? Color.accentColor.opacity(0.19):.clear,in:.rect(cornerRadius:5))
                    }.buttonStyle(.plain)
                }
            }
            Divider().frame(height:14)
            ViewThatFits(in:.horizontal){
                HStack(spacing:9){
                    Text(amount(totals.isEmpty ? nil:totals.reduce(0,+))+" tok")
                    if !rates.isEmpty{Text(String(format:"≈%.1f tok/s",rates.reduce(0,+))).foregroundStyle(AgentColor.adaptive("inProgress"))}
                }.fixedSize()
                EmptyView()
            }.font(.system(size:11,weight:.medium,design:.monospaced)).help(tr("Total tokens include the main session and may include inherited history. Speed combines each running agent’s average output over the last 60 seconds.", "含主线程的已记录累计 Token 之和，可能包含继承历史。速率为运行中线程近 60 秒输出均值之和。"))
            Spacer(minLength:2)
            HStack(spacing:4){
                Image(systemName:"magnifyingglass")
                TextField(tr("Search agents", "搜索 Agent"),text:$find).textFieldStyle(.plain).focused($searching)
                    .onSubmit {if !hits.isEmpty{match=(match+1)%hits.count}}
                    .onExitCommand {if !find.isEmpty{find=""}else{searching=false}}
                if !find.isEmpty && !hits.isEmpty{Text("\(match % hits.count + 1)/\(hits.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)}
                if !find.isEmpty{Button{find=""}label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain).accessibilityLabel(tr("Clear Search", "清除搜索"))}
            }.padding(.horizontal,7).frame(minWidth:80,idealWidth:144,maxWidth:144).frame(height:23).background(.quaternary,in:.rect(cornerRadius:7))
        }.font(.system(size:11,weight:.medium)).lineLimit(1).padding(.horizontal,10).frame(height:34)
    }
}
