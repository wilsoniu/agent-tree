import SwiftUI
import AppKit
@main struct RenderSetup {
    @MainActor static func main() throws {
        _=NSApplication.shared.setActivationPolicy(.prohibited)
        for i in 0...4 {
            let session=SetupSession()
            var c=SetupCheck()
            c.limit=i==0 ? 8:i==1 ? 48:nil
            if i==1{c.guidance=true;c.nested=true}
            if i==2{c.configProblem="未找到 config.toml";c.instructionProblem="未找到 AGENTS.md"}
            session.check=c
            let dark=i==1 || i>=3
            let main=Welcome(session:session,close:{},page:i==3 ? 1:0,preview:i==4).background(Color(nsColor:.windowBackgroundColor))
                .environment(\.colorScheme,dark ? .dark:.light)
            let view=NSHostingView(rootView:main)
            let area=CGRect(x:0,y:0,width:552,height:535)
            let window=NSWindow(contentRect:area,styleMask:.borderless,backing:.buffered,defer:false)
            window.appearance=NSAppearance(named:dark ? .darkAqua:.aqua)
            window.contentView=view;view.frame=area
            let buffer=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:1104,pixelsHigh:1070,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:32)!
            buffer.size=area.size
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until:Date().addingTimeInterval(0.20))
            view.layoutSubtreeIfNeeded()
            view.cacheDisplay(in:area,to:buffer)
            let data=buffer.representation(using:.png,properties:[:])!
            try data.write(to:URL(fileURLWithPath:"build/welcome-\(i).png"))
            print("sample",i,data.count)
            withExtendedLifetime(window){}
        }
    }
}
