import SwiftUI
import AppKit
@main struct AgentTree:App {
    @AppStorage("appLanguage") private var language = "auto"
    init(){
        let args=Array(CommandLine.arguments.dropFirst())
        if let arg=args.first,arg.hasPrefix("--"){
            do {
                let store=MonitorStore(home:CodexPaths.home)
                if arg=="--check-setup" {
                    let c=SetupCheck.read(home:CodexPaths.home)
                    print("setup limit=\(c.limit.map(String.init) ?? "default") legacy=\(c.legacy) guidance=\(c.guidance) nested=\(c.nested) ready=\(c.ready)")
                    exit(0)
                }
                if arg=="--check-link" {
                    guard let url=URL(string:"codex://threads/"+UUID().uuidString),let handler=NSWorkspace.shared.urlForApplication(toOpen:url) else{exit(1)}
                    print(handler.path);exit(0)
                }
                if arg=="--snapshot" || (arg=="--detail" && args.count==2){
                    let result=try arg=="--snapshot" ? store.snapshot():store.detail(id:args[1])
                    FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject:result));exit(0)
                }
                guard arg=="--check-ui" else{exit(1)}
                let decoder=JSONDecoder()
                let a=try decoder.decode(Snapshot.self,from:JSONSerialization.data(withJSONObject:store.snapshot())).sessions
                guard let s=a.first(where:{$0.count==48}) ?? a.first else { print("No local sessions");exit(1) }
                let rows=try decoder.decode(Detail.self,from:JSONSerialization.data(withJSONObject:store.detail(id:s.id))).nodes
                var layout=StableLayout()
                let grouped=Dictionary(grouping:rows,by:{$0.parentId ?? ""}).mapValues{$0.map(\.id)}
                layout.update(root:s.id,children:grouped,lanes:4)
                precondition(rows.count==layout.boxes.count)
                let app=NSApplication.shared
                app.setActivationPolicy(.prohibited)
                let host=NSHostingView(rootView:Dashboard())
                host.frame=NSRect(x:0,y:0,width:1380,height:860)
                host.layoutSubtreeIfNeeded()
                print("OK sessions=\(a.count) nodes=\(rows.count) tokens=\(rows.compactMap(\.total).count) context=\(rows.compactMap(\.context).count)");exit(0)
            } catch {print(error);exit(1)}
        }
    }
    func send(_ name:String){NotificationCenter.default.post(name:Notification.Name("agentCommand"),object:name)}
    var body:some Scene{
        Window("Agent Tree",id:"dashboard"){
            Dashboard().environment(\.locale, Locale(identifier: appLanguage(language) == "zh" ? "zh-Hans" : "en"))
        }
            .defaultSize(width:1390,height:870)
            .windowToolbarStyle(.unifiedCompact)
            .commands{
                CommandGroup(replacing:.appInfo) {
                    Button(tr("About Agent Tree", "关于 Agent Tree")) {
                        let title = tr("Built by Wilson", "由 Wilson 开发")
                        let link = tr("Star on GitHub", "在 GitHub 上加星")
                        let credits = NSMutableAttributedString(string: title + "\n")
                        credits.append(NSAttributedString(string: link, attributes: [.link: projectURL]))
                        let centered = NSMutableParagraphStyle()
                        centered.alignment = .center
                        credits.addAttribute(.paragraphStyle, value: centered, range: NSRange(location: 0, length: credits.length))
                        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
                    }
                }
                CommandGroup(replacing:.help) {
                    Picker(tr("Language", "语言"), selection: $language) {
                        Text(tr("Automatic", "跟随系统")).tag("auto")
                        Text(verbatim:"English").tag("en")
                        Text(verbatim:"简体中文").tag("zh")
                    }.pickerStyle(.menu)
                    Divider()
                    Button(tr("Guide and Parallel Settings", "使用指南与并行设置")){send("guide")}.keyboardShortcut("/",modifiers:[.command,.shift])
                    Divider()
                    Link(tr("Agent Tree by Wilson · Star on GitHub", "Wilson 的 Agent Tree · 在 GitHub 上加星"), destination: projectURL)
                }
                CommandGroup(after:.toolbar){
                    Button(tr("Agent Graph", "关系图")){send("map")}.keyboardShortcut("1")
                    Button(tr("Metrics Table", "指标表")){send("list")}.keyboardShortcut("2")
                    Button(tr("Fit Graph", "显示全部")){send("fit")}.keyboardShortcut("0")
                    Button(tr("Actual Size", "实际大小")){send("actual")}.keyboardShortcut("9")
                    Button(tr("Zoom In", "放大")){send("plus")}.keyboardShortcut("=")
                    Button(tr("Zoom Out", "缩小")){send("minus")}.keyboardShortcut("-")
                    Button(tr("Search Sessions", "搜索会话")){send("sessions")}.keyboardShortcut("k")
                    Button(tr("Search Agents", "搜索 Agent")){send("find")}.keyboardShortcut("f")
                    Button(tr("Refresh", "刷新")){send("refresh")}.keyboardShortcut("r")
                }
            }
    }
}
