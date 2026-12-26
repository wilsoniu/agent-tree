import AppKit
import SwiftUI

/// Miniatures for the tree and table. Every run is drawn on the current device grid.
enum AgentAvatar {
    // A motif has a transparent gutter. The one-cell ink contour is added once at launch.
    private struct Run {
        let x, end, y: Int
        let key: UInt8
    }
    private struct Motif {
        let runs: [Run]
        init(_ text: String) {
            let rows = text.split(separator: "/").map { Array($0.utf8) }
            let width = rows.map(\.count).max() ?? 0
            precondition(width <= 14 && rows.count <= 14)
            let x0 = (18 - width) / 2, y0 = (18 - rows.count) / 2
            var board = [UInt8](repeating: 0, count: 18 * 18)
            for (y, row) in rows.enumerated() {
                for (x, key) in row.enumerated() where key != 46 {
                    let index = (y + y0) * 18 + x + x0
                    board[index] = key
                    for neighbor in [index-1, index+1, index-18, index+18] where board[neighbor] == 0 {
                        board[neighbor] = 79 // O, contour
                    }
                }
            }
            var lines: [Run] = []
            for y in 0..<18 {
                var x = 0
                while x < 18 {
                    let key = board[y * 18 + x]
                    var end = x + 1
                    while end < 18 && board[y * 18 + end] == key { end += 1 }
                    if key != 0 { lines.append(Run(x: x, end: end, y: y, key: key)) }
                    x = end
                }
            }
            runs = lines
        }
    }
    private static let terminal = Motif(
        ".....YY......./......Y......./.HHHHHHHHHHHH./.FFFFFFFFFFFS./.FNNNNNNNNNNS./.FNTNNNNNWNNS./.FNNTNNNNNNNS./.FNNNTNNNNNNS./.FNNTNNNNNNNS./.FNTNNNTTTNNS./.FNNNNNNNNNNS./.FSSSSSSSSSYS./...SS....SS..."
    )
    private static let friends = [
        // 01 – kitten
        "HH........HH/HFH......HFH/HPPHHHHHHPPS/HPPFFSFSFPPS/HFFFFFFFFFFS/HFFEFFFFEFFS/FFFEFFFFEFFS/FBBFWWWWFBBS/FSFWWEEWWFSS/.FSWWBBWWSS./..SSSSSSSS..",
        // 02 – rabbit
        "..HH....HH../.HPFH..HFPH./.HPFH..HFPH./.HPFH..HFPH./.HPFHHHHFPH./.HFFFFFFFFS./HFFFFFFFFFFS/HFFEFFFFEFFS/FFFEFFFFEFFS/FBBFFBBFFBBS/.FFFEFFEFFS./..FSSEESSF../...SSSSSS...",
        // 03 – frog
        "..HHH....HHH../.HWWWFFFFWWWS./.HWEWFFFFWEWS./.FWEWFFFFWEWS./HFFFFFFFFFFFFS/FBBFFFFFFFFBBS/FFFEFFFFFFEFFS/.FFWEEEEEEWFS./.FSWWWWWWWWSS./..SSSSSSSSSS..",
        // 04 – honey bear
        ".HHH....HHH./HPPFH..HFPPS/HPPFHHHHFPPS/.HFFFFFFFFS./.HFFFFFFFFS./HFFEFFFFEFFS/HFFEFFFFEFFS/FBBFWWWWFBBS/FFFWWEEWWFSS/.FFWWEEWWSS./..FSWWWWSS../...SSSSSS...",
        // 05 – sprout
        "..GGG........./..GGTG..GGGG../....GGGGTTG.../......GGGG..../......G......./....HHHHHH..../..HHHFFFFFSS../.HFFFFFFFFFFS./.HFFEFFFFEFFS./.HFFEFFFFEFFS./.FBBFEFFEFBBS./..FFFFEEFFSS../...SSSSSSSS...",
        // 06 – fox
        "HH..........HH/HFHH......HHFS/HPFFHHHHHHFFPS/HPPFFFFFFFFPPS/.HFHFFFFFFHFS./.HFFEFFFFEFFS./.FFFEFFFFEFFS./.WBBFFWWFFBBW./..WWWEEEEWWW../...WWWEEWWW.../.....WWWW.....",
        // 07 – penguin with scarf
        "....HHHH..../..HHFFFFFF../.HFFFFFFFFS./.HWWWFFWWWS./.HWWEWWEWWS./.FWWEWWEWWS./.WBBYYYYBBW./..WWWYYWWW../.AAAAAAAAAA./FAAAAAAASASF/FSWWWWWWAASS/.SWWWWWWAAS./..YYY..YYY..",
        // 08 – moon ghost
        "....HHHH..../..HHFFFFHH../.HFFFFFFFFS./.HFFFFFFFFS./HFFEFFFFEFFS/HFFEFFFFEFFS/HBBFFEEFFBBS/HFFFFEEFFFFS/FFFHFFFFHFFS/FSSFFFFFFSSF/S..SFSSFS..S/....S..S....",
        // 09 – octopus
        ".....HHHH...../...HHHFFFFF.../..HHFFFFFFFS../..HFFFFFFFFS../.HFFEFFFFEFFS./.FFFEFFFFEFFS./.FBBFWWWWFBBS./..FFFWEEWFFS../..FFFWEEWFFS../.FSSSFWWFSSSF./FF.FSFFFFSS.SS/SS.FS.SS.SS.SS/...SS....SS...",
        // 10 – spaniel
        "....HHHHHH..../.SSSHWWFFHSSS./SFFSFWWFFFSFFS/SFFSFWWFFFSFFS/SFFSEWWFFESFFS/SFFSEWWFFESFFS/SSFSBWWWWBSFSS/.SSSWWEEWWSSS./...SWWEEWWS.../....WWPPWW..../......PP......",
        // 11 – whale
        "....T.T......./.....T......../....HHHH....../..HHFFFFFH..../.HHFFFFFFFH.FF/.HFFFFFFFFFSFS/FFFEFFFEFFFFSS/FFFEFFFEFFFFS./FBBFFFFFBBSS../.FWWEEWWWW..../..WWWWWWW.....",
        // 12 – duckling
        "......FF..../....HFF...../..HHHHHHHH../.HHFFFFFFFS./.HFFFFFFFFS./HFFEFFFFEFFS/HFFEFFFFEFFS/HBBFYYYYFBBS/FFFYYYYYYFFS/.FFFAAAAFFS./..FSSSSSSF..",
        // 13 – pocket robot
        "......AA....../......AA....../......OO....../..HHHHHHHHHH../.HFFFFFFFFFFS./.FNNNNNNNNNNS./FFNTTNNNNTTNSS/FFNTTNNNNTTNSS/FFNTTNNNNTTNSS/.FNNNNTTNNNNS./.FFSSSSSSSSSS./...SFFSSFFS.../....SS..SS....",
        // 14 – space invader
        "..HH......HH../....H....H..../...HHHHHHHH.../..HHFFFFFFFS../.HFFFFFFFFFFS./.HFEEFFFFEEFS./HFFEEFFFFEEFFS/HBBFFFFFFFFBBS/HFFFFEEEEFFFFS/H.SFFFFFFFFS.S/...SS....SS.../..SS......SS..",
        // 15 – unicorn
        "......YY....../......YY....../.HH..AYYA..HH./.HPHGGAATTHPS./.HPPAAAAATTPS./.HFFAAAPPPFFS./.HFFFAAPFFFFS./.HFFEFFFFEFFS./.FFFEFFFFEFFS./.FBBFWWWWFBBS./..FFWEWWEWFS../...SWWWWWWS.../....SSSSSS....",
        // 16 – axolotl
        "AA..........AA/.AA.HHHHHH.AA./.AHHHFFFFFHHA./..HFFFFFFFFS../AAHFFFFFFFFSAA/.AHFEFFFFEFSA./..FFEFFFFEFS../.AFBBFEEFBBSA./AAFFFFFFFFSSAA/..WSSFFFFSSW../....SSSSSS....",
        // 17 – tiny bat
        "...HH....HH.../...HFH..HFH.../H..HPPHHPPS..H/HF.HFFFFFFS.FS/HFFHFFFFFFSFFS/HSFHEFFFFESFSS/.SFHEFFFFESFS./.SSFBFEEFBFSS./.S.SFWWWWFS.S./....SWFFWS..../.....SSSS.....",
        // 18 – bumblebee
        "...N......N.../....N....N..../..TT.HHHH.TT../.TWWTFFFFTWWT./.TTHFFHHFFHTT./..HFEFFFFEFS../..HFEFFFFEFS../..FBBFEEFBBS../...NNNNNNNN.../...FFYYYYFF.../....NNNNNN..../.....FYYF...../......NN......",
        // 19 – happy star
        "......HH....../.....HFFH...../.....HFFS...../....HFFFFS..../HHHHFFFFFFHHHH/HFFEFFFFFFEFFS/.HFEFFFFFFEFS./..BBFEFFEFBB../...FFFEEFFS.../...FSSFFSSF.../..HFFSSSSFFS../..SFS....SFS../..SS......SS..",
        // 20 – owl
        "HH........HH/HFHH....HHFS/HFFFHHHHFFFS/HFFFFFFFFFFS/.WWWFFFFWWW./HWWEWFFWEWWS/HWWEWYYWEWWS/HWWWYYYYWWWS/.FBBFYYFBBS./.FFWWWWWWFS./..SWFWWFWS../...SWWWWS.../...YY..YY..."
    ].map { Motif($0) }

    // The background stays pastel in both appearances to preserve a crisp silhouette.
    private struct Paint {
        let day, night: CGColor
        let colors: [UInt8:CGColor]
        init(_ rgb: Int, _ other: Int) {
            func mix(_ a: Int, _ b: Int = 0, _ t: Double = 0) -> CGColor {
                func c(_ n: Int) -> CGFloat {
                    let x = Double((a >> n) & 255), y = Double((b >> n) & 255)
                    return CGFloat((x + (y-x)*t)/255)
                }
                return CGColor(srgbRed: c(16), green:c(8), blue:c(0), alpha:1)
            }
            day = mix(rgb, 0xffffff, 0.82)
            night = mix(rgb, 0xf7f8ff, 0.66)
            let table: [(String, CGColor)] = [
                ("O", mix(rgb, 0x15142d, 0.72)), ("E", mix(0x1A1938)),
                ("F", mix(rgb)), ("S", mix(rgb,0x48376c,0.30)), ("H", mix(rgb,0xffffff,0.45)),
                ("B", mix(0xff7795)), ("P", mix(0xffaec5)), ("G", mix(0x47c97d)),
                ("W", mix(0xfffcf5)), ("N", mix(0x24273f)), ("A", mix(other)),
                ("Y", mix(0xffbc2d)), ("T", mix(0x75f3f6))
            ]
            colors = Dictionary(uniqueKeysWithValues: table.map { ($0.0.utf8.first!, $0.1) })
        }
    }
    private static let paints = [
        Paint(0x8D8EFF,0xffd13f), Paint(0xffa151,0xee5b45), Paint(0x53d6b2,0xff706f),
        Paint(0xe989d9,0x896bf8), Paint(0x59b9ff,0xff6767), Paint(0xaf8cff,0xf4729e),
        Paint(0xffd54f,0xff6e43), Paint(0x93db5f,0xfb6069), Paint(0xff8c83,0xffd255),
        Paint(0x58d7e4,0xf66ca7), Paint(0xf1b780,0x9d6aeb), Paint(0xb2baf7,0xf56391)
    ]
    static func draw(id: String, root: Bool, in rect: CGRect, dark: Bool, scale: CGFloat) {
        guard let c = NSGraphicsContext.current?.cgContext, !rect.isEmpty else { return }
        var hash: UInt64 = 14695981039346656037
        for byte in id.utf8 { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        let index = Int(hash % UInt64(friends.count))
        let motif = root ? terminal : friends[index]
        // Mix neighboring identifiers across palettes, even when only the suffix changes.
        let chroma = (hash ^ (hash >> 31)) &* 0x9e3779b97f4a7c15
        let paint = paints[root ? 4 : Int((chroma >> 33) % UInt64(paints.count))]
        let tile = paints[root ? 4 : Int((chroma >> 15) % UInt64(paints.count))]
        let mirror = !root && ((hash >> 11) & 1) == 1
        let side = min(rect.width, rect.height), s = max(1,scale)
        let rect = CGRect(x:rect.midX-side/2, y:rect.midY-side/2, width:side, height:side)
        c.saveGState()
        defer { c.restoreGState() }
        c.setFillColor(dark ? tile.night : tile.day)
        let corner = side * 0.24
        c.addPath(CGPath(roundedRect:rect, cornerWidth:corner, cornerHeight:corner, transform:nil))
        c.fillPath()
        c.setShouldAntialias(false)
        let step = side/18
        let xs = (0...18).map { ((rect.minX + CGFloat($0)*step)*s).rounded()/s }
        let ys = (0...18).map { ((rect.minY + CGFloat($0)*step)*s).rounded()/s }
        for run in motif.runs {
            let x = mirror ? 18-run.end : run.x, end = mirror ? 18-run.x : run.end
            guard let ink = paint.colors[run.key] else { continue }
            c.setFillColor(ink)
            c.fill(CGRect(x:xs[x], y:ys[run.y], width:xs[end]-xs[x], height:ys[run.y+1]-ys[run.y]))
        }
    }
}

private final class SpriteView: NSView {
    var identity = ""
    var root = false
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        AgentAvatar.draw(id: identity, root: root, in: bounds, dark: effectiveAppearance.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua, scale: window?.backingScaleFactor ?? 2)
    }
}

struct AvatarView: NSViewRepresentable {
    let id: String
    let root: Bool
    func makeNSView(context: Context) -> NSView { SpriteView(frame:.zero) }
    func updateNSView(_ nsView: NSView, context: Context) {
        guard let sprite = nsView as? SpriteView, sprite.identity != id || sprite.root != root else {return}
        sprite.identity = id
        sprite.root = root
        sprite.needsDisplay = true
    }
}
