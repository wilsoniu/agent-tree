import AppKit
import SwiftUI
import QuartzCore

// Synthetic input only. No monitor database, real chats, desktop capture or input events.
@main struct GraphBench {
    static func fixture(_ tick:Int) throws -> [Agent] {
        var all:[[String:Any]] = []
        let jobs = ["检查视图缩放与节点定位", "拆分状态更新与布局计算", "生成预览和导出测试", "渲染深色与浅色主题", "检查画布交互和拖动"]
        let stamp = 1_790_000_000_000
        func id(_ i:Int)->String { String(format:"00000000-0000-4000-8000-%012d",i) }
        for i in 0...48 {
            let parent = (i <= 8 ? 0 : 1 + (i-9)/5)
            let kind = i % 5
            let delta = i%4 == 0 ? tick : 0
            let status = ["inProgress","completed","failed","interrupted","inProgress"][kind]
            let role = ["layout","state","preview","theme","input"][kind]
            var a:[String:Any] = ["id":id(i), "name":"Agent \(i)", "path":i == 0 ? "/root" : "/root/\(role)_\(i)", "model":"gpt-6.3-astra", "effort":"high",
                                 "status":status,"task":jobs[kind],"activity":jobs[kind] + " · \(i + delta)",
                                 "createdAt":stamp,"startedAt":stamp,"updatedAt":stamp + delta*1000,"durationMs":(90+i+delta)*1000,
                                 "total":10000+i*250+delta*100,"context":25000+i*2100,"window":150000,"rate":Double(12 + delta),"events":[]]
            if i>0 { a["parentId"] = id(parent) }
            all.append(a)
        }
        return try JSONDecoder().decode([Agent].self, from: JSONSerialization.data(withJSONObject: all))
    }

    @MainActor static func main() throws {
        _ = NSApplication.shared.setActivationPolicy(.prohibited)
        let prefix = CommandLine.arguments[1]
        let datasets = try (0...6).map(fixture)
        let size = NSSize(width:1240,height:840)
        func graph(_ tick:Int,_ zoom:Int)->some View {
            Graph(nodes:datasets[tick],enabled:true,selected:nil,inspect:{_ in},folded:.constant([]),fit:0,zoom:zoom)
                .frame(width:size.width,height:size.height)
                .background(Color(nsColor:.windowBackgroundColor))
                .environment(\.colorScheme,.light)
        }
        let host = NSHostingView(rootView:graph(0,0))
        let window = NSWindow(contentRect:NSRect(origin:.zero,size:size),styleMask:.borderless,backing:.buffered,defer:false)
        window.appearance = NSAppearance(named:.aqua)
        window.contentView = host
        host.frame = NSRect(origin:.zero,size:size)
        let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:Int(2*size.width),pixelsHigh:Int(2*size.height),
                                  bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:32)!
        rep.size = size
        func settle(_ delay:Double) {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until:Date().addingTimeInterval(delay))
            host.layoutSubtreeIfNeeded()
            CATransaction.flush()
        }
        func image() { host.cacheDisplay(in:host.bounds,to:rep) }
        func save(_ tag:String)throws->Data {
            let data = rep.representation(using:.png,properties:[:])!
            try data.write(to:URL(fileURLWithPath:prefix+"-"+tag+".png"))
            guard let bytes = rep.bitmapData else { fatalError("No bitmap data") }
            var dark=0
            for y in stride(from:0,to:rep.pixelsHigh,by:3) {
                for x in stride(from:0,to:rep.pixelsWide,by:3) {
                    let p = bytes.advanced(by:y*rep.bytesPerRow + x*4)
                    if p[0]<160 && p[1]<160 && p[2]<160 && p[3]>160 {dark+=1}
                }
            }
            print("\(tag) 2x png=\(data.count) bytes dark-samples=\(dark)");fflush(stdout)
            guard dark > 300, data.count > 30_000 else { fatalError("Empty capture, timings invalid") }
            return data
        }
        func cpu()->Double {Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID))/1_000_000}
        var timings:[String:[Double]] = [:]
        func sample(_ kind:String,_ body:()->Void) {
            let t=cpu()
            autoreleasepool { body() }
            timings[kind,default:[]].append(cpu()-t)
        }
        settle(0.15); image(); settle(0.06); image()
        let baseline = try save("base")
        for k in 1...6 {
            sample("unchanged snapshot") { image() }
            sample("activity + snapshot") {host.rootView=graph(k,0);settle(0.025);image()}
            if k == 1 { guard try save("update") != baseline else {fatalError("metadata did not redraw")} }
        }
        for z in [2,4,6,8,10,12] {
            sample("zoom + snapshot") {host.rootView=graph(6,z);settle(0.025); image()}
        }
        settle(0.10);image()
        guard try save("zoom") != baseline else {fatalError("zoom did not redraw")}
        for name in timings.keys.sorted() {
            let t=timings[name]!.sorted()
            print(String(format:"%@ CPU ms mean %.2f median %.2f (n=%d)",name,t.reduce(0,+)/Double(t.count),(t[2]+t[3])/2, t.count))
        }
        print("Synthetic 49 nodes, 1240x840 pt. Process CPU includes offscreen NSView capture. Not FPS or GPU timing.")
        withExtendedLifetime(window) {}
    }
}
