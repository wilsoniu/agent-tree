import CoreGraphics
import ImageIO
import Foundation

// Draw in a 1024 × 1024 coordinate space with the origin at the top left.
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ value: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: rgb, components: [
        CGFloat((value >> 16) & 255) / 255, CGFloat((value >> 8) & 255) / 255,
        CGFloat(value & 255) / 255, alpha
    ])!
}

func gradient(_ colors: [CGColor], _ stops: [CGFloat]) -> CGGradient {
    CGGradient(colorsSpace: rgb, colors: colors as CFArray, locations: stops)!
}

func context(_ size: Int) -> CGContext {
    CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
              space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

func shell(_ inset: CGFloat = 0) -> CGPath {
    let path = CGMutablePath()
    let a = 100 + inset, b = 1024 - a, r: CGFloat = 240
    path.move(to: .init(x: a+r, y: a))
    path.addLine(to: .init(x: b-r, y: a))
    for n in 0..<4 {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            var (px, py) = (b-x, a+y)
            for _ in 0..<n { (px, py) = (1024-py, px) }
            return .init(x: px, y: py)
        }
        path.addCurve(to: point(55,55), control1: point(143,0), control2: point(94,16))
        path.addCurve(to: point(0,r), control1: point(16,94), control2: point(0,143))
        path.addLine(to: point(0,b-a-r))
    }
    path.closeSubpath()
    return path
}

func render(_ size: Int) -> CGImage {
    let workSize = max(1024, size * 2)
    let scale = CGFloat(workSize) / 1024
    let c = context(workSize)
    c.scaleBy(x: scale, y: scale)
    c.translateBy(x: 0, y: 1024)
    c.scaleBy(x: 1, y: -1)
    func shade(_ path: CGPath, _ ink: CGColor, _ y: CGFloat, _ blur: CGFloat, _ dark: CGColor) {
        c.saveGState()
        c.setShadow(offset: .init(width: 0, height: -y * scale), blur: blur * scale, color: dark)
        c.addPath(path)
        c.setFillColor(ink)
        c.fillPath()
        c.restoreGState()
    }
    func glow(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ ink: Int, _ alpha: CGFloat) {
        let point = CGPoint(x:x, y:y)
        c.drawRadialGradient(gradient([color(ink,alpha), color(ink,0)], [0,1]),
                             startCenter: point, startRadius: 0, endCenter: point, endRadius: r, options: [])
    }
    let base = shell()
    shade(base, color(0x1638BD), 15, 28, color(0x061638, 0.25))
    shade(base, color(0x2354EE), 4, 8, color(0x00144D, 0.2))
    c.saveGState()
    c.addPath(base); c.clip()
    c.drawLinearGradient(
        gradient([color(0x479BFF), color(0x3260FF), color(0x293FF0), color(0x2221CD)],
                 [0, 0.43, 0.74, 1]),
        start: .init(x: 355,y: 100), end: .init(x: 680,y: 924), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    glow(190, 105, 610, 0x8ED6FF, 0.39)
    glow(880, 170, 510, 0x9C8BFF, 0.30)
    glow(120, 960, 545, 0x138EFF, 0.73)
    glow(740, 1100, 430, 0x9D76FF, 0.37)
    // The thin inner rim and the soft highlight share the same continuous outline.
    c.saveGState()
    c.addPath(shell(3)); c.setLineWidth(7); c.replacePathWithStrokedPath(); c.clip()
    c.drawLinearGradient(gradient([color(0xFFFFFF,0.58),color(0xFFFFFF,0.04),color(0xC4E8FF,0.30)],[0,0.5,1]),
                         start: .init(x: 512,y: 100), end: .init(x: 512,y: 924), options: [])
    c.restoreGState()
    c.drawLinearGradient(gradient([color(0xFFFFFF,0.19),color(0xFFFFFF,0)], [0,1]),
                         start: .init(x: 512,y:100), end: .init(x: 512,y:144), options: [])
    c.restoreGState()

    let small = size <= 32
    let root = CGPoint(x: 512,y: 329)
    let children = [CGPoint(x: 319,y: 686),CGPoint(x: 705,y: 686)]
    let trunkWidth: CGFloat = small ? 65 : 54
    let rootRadius: CGFloat = small ? 120 : 110
    let childRadius: CGFloat = small ? 97 : 89
    func disc(_ p: CGPoint, _ r: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x:p.x-r,y:p.y-r,width:2*r,height:2*r), transform:nil)
    }
    let branches = CGMutablePath()
    branches.move(to: children[0])
    branches.addLine(to: .init(x: 319,y: 590))
    branches.addCurve(to: .init(x: 387,y: 522), control1: .init(x: 319,y: 545), control2: .init(x: 342,y: 522))
    branches.addLine(to: .init(x: 637,y: 522))
    branches.addCurve(to: .init(x: 705,y: 590), control1: .init(x: 682,y: 522), control2: .init(x: 705,y: 545))
    branches.addLine(to: children[1])
    branches.move(to: root)
    branches.addLine(to: .init(x: 512,y: 522))
    var glyph = branches.copy(strokingWithWidth: trunkWidth, lineCap: .round, lineJoin: .round, miterLimit: 2)
    glyph = glyph.union(disc(root, rootRadius))
    for child in children { glyph = glyph.union(disc(child, childRadius)) }
    shade(glyph, color(0xC5DAFF), 18, 32, color(0x000A8D,0.36))
    shade(glyph, color(0xD9EDFF), 5, 7, color(0x0D2286,0.20))
    c.saveGState()
    c.translateBy(x: 0,y: -4)
    c.addPath(glyph); c.clip()
    c.drawLinearGradient(gradient([color(0xFFFFFF), color(0xF5FAFF), color(0xEAF6FF)],[0,0.53,1]),
                         start: .init(x: 512,y: 300), end: .init(x: 512,y: 790), options: [.drawsBeforeStartLocation])
    c.restoreGState()

    let center = disc(root, small ? 55 : 51)
    c.saveGState()
    c.addPath(center); c.clip()
    c.drawLinearGradient(gradient([color(0x264FE0),color(0x4587FD)],[0,1]),
                         start: .init(x:512,y:275), end: .init(x:512,y:390), options: [.drawsBeforeStartLocation,.drawsAfterEndLocation])
    c.restoreGState()
    let output = context(size)
    output.interpolationQuality = .high
    output.draw(c.makeImage()!, in: .init(x: 0, y: 0, width:size, height:size))
    return output.makeImage()!
}

func element(_ type: String, _ payload: Data) -> Data {
    precondition(type.utf8.count == 4)
    var bytes = UInt32(payload.count + 8).bigEndian
    return Data(type.utf8) + withUnsafeBytes(of: &bytes) { Data($0) } + payload
}

// ICNS container with all ten current macOS PNG representations.
let formats = [(16, "icp4"), (32, "ic11"), (32, "icp5"), (64, "ic12"), (128, "ic07"),
               (256, "ic13"), (256, "ic08"), (512, "ic14"), (512, "ic09"), (1024, "ic10")]
var representations = Data()
var images: [Int:Data] = [:]
for (pixels, type) in formats {
    if images[pixels] == nil {
        let png = NSMutableData()
        let output = CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(output, render(pixels), nil)
        precondition(CGImageDestinationFinalize(output))
        images[pixels] = png as Data
    }
    representations.append(element(type, images[pixels]!))
}
try images[256]!.write(to: URL(fileURLWithPath:"preview.png"), options:.atomic)
try element("icns", representations).write(to: URL(fileURLWithPath:"../app.icns"), options:.atomic)
