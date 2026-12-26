import SwiftUI
import AppKit

extension NSColor {
    convenience init(hex value:Int) {
        self.init(srgbRed: CGFloat((value >> 16) & 255) / 255,
                  green: CGFloat((value >> 8) & 255) / 255, blue: CGFloat(value & 255) / 255, alpha: 1)
    }
}

enum AgentColor {
    static func tone(_ status: String, dark: Bool) -> NSColor {
        switch status {
        case "inProgress": return dark ? liveDark : liveLight
        case "completed": return dark ? doneDark : doneLight
        case "failed": return dark ? errorDark : errorLight
        case "stale": return dark ? staleDark : staleLight
        default: return dark ? pauseDark : pauseLight
        }
    }
    static let liveDark = NSColor(hex: 0x54EDBA), liveLight = NSColor(hex: 0x007654)
    static let doneDark = NSColor(hex: 0x81B6FF), doneLight = NSColor(hex: 0x1D5BB8)
    static let errorDark = NSColor(hex: 0xFF827F), errorLight = NSColor(hex: 0xC12D3B)
    static let staleDark = NSColor(hex: 0xC5A2FF), staleLight = NSColor(hex: 0x8141C7)
    static let pauseDark = NSColor(hex: 0xFFC165), pauseLight = NSColor(hex: 0x9B5400)
    static func adaptive(_ status:String) -> Color {
        Color(nsColor:NSColor(name:nil) { appearance in
            tone(status, dark:appearance.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua)
        })
    }
}

struct CanvasInk {
    let dark: Bool
    let field,grid,link,trace,card,border,primary,secondary,muted,selection:NSColor
    init(dark:Bool) {
        self.dark = dark
        field = NSColor(hex:dark ? 0x101215 : 0xF1F3F6)
        grid = NSColor(hex:dark ? 0x30343C : 0xCFD5DF)
        link = NSColor(hex:dark ? 0x677281 : 0x8997AC)
        trace = NSColor(hex:dark ? 0x57CDFB : 0x006EDC)
        card = NSColor(hex:dark ? 0x1D2026 : 0xFFFFFF)
        border = NSColor(hex:dark ? 0x464C57 : 0xBDCAD9)
        primary = NSColor(hex:dark ? 0xFBFCFF : 0x101521)
        secondary = NSColor(hex:dark ? 0xEBEEF4 : 0x202935)
        muted = NSColor(hex:dark ? 0xBBC4D1 : 0x4F5D70)
        selection = NSColor(hex:dark ? 0x7CDDFF : 0x0066D9)
    }
}
