import Foundation
import CoreGraphics

@main struct CanvasCheck {
    // Every line or rounded elbow stays outside card interiors, including
    // cards placed between a parent and a child that was spawned much later.
    static func checkEdge(_ path: CGPath, parent: CGRect, child: CGRect, boxes: [CGRect]) {
        var last: CGPoint?
        path.applyWithBlock { pointer in
            let element = pointer.pointee
            let p = element.points
            if element.type == .moveToPoint {
                precondition(last == nil)
                precondition(parent.insetBy(dx: -0.01, dy: -0.01).contains(p[0]))
                last = p[0]
                return
            }
            let start = last!
            let end: CGPoint
            var points = [start, p[0]]
            switch element.type {
            case .addLineToPoint:
                end = p[0]
                precondition(start.x == end.x || start.y == end.y)
            case .addQuadCurveToPoint:
                end = p[1]
                points.append(end)
            default: preconditionFailure("Unexpected route element")
            }
            // The Bezier hull, not only samples, is enclosed by this rectangle.
            let xs = points.map(\.x), ys = points.map(\.y)
            let region = CGRect(x: xs.min()!, y: ys.min()!,
                                width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
                .insetBy(dx: -0.1, dy: -0.1)
            for card in boxes {
                precondition(!region.intersects(card.insetBy(dx: 0.2, dy: 0.2)), "Route crosses \(card)")
            }
            last = end
        }
        precondition(last == CGPoint(x: child.minX, y: child.midY))
    }

    static func check(_ layout: StableLayout, _ branches: [String: [String]],
                      fixed: [String: CGRect] = [:]) {
        let canvas = CGRect(origin: .zero, size: layout.size)
        let all = Array(layout.boxes.values)
        precondition(layout.links.count + 1 == all.count)
        for (i, rect) in all.enumerated() {
            precondition(canvas.contains(rect) && rect.width >= 200 && rect.width <= 254)
            precondition(rect.height == 68)
            for next in all.dropFirst(i + 1) { precondition(!rect.intersects(next)) }
        }
        for (name, rect) in layout.boxes {
            if let old = fixed[name] { precondition(rect == old) }
            for id in branches[name] ?? [] {
                let child = layout.boxes[id]!, link = layout.links[id]!
                precondition(canvas.contains(link.boundingBoxOfPath))
                checkEdge(link, parent: rect, child: child, boxes: all)
            }
        }
    }

    static func main() {
        for lane in [1, 2, 3, 4, 6] {
            var layout = StableLayout()
            var branches = ["root": (1...20).map { String($0) }]
            for (n, count) in [0, 4, 4, 10, 3, 3, 3, 1].enumerated() {
                branches[String(n + 1)] = (0..<count).map { "\(n + 1).\($0)" }
            }
            layout.update(root: "root", children: branches, lanes: lane)
            let before = layout.boxes
            precondition(before.count == 49 && before["root"]!.midX == layout.size.width / 2)
            precondition(before["4"]!.minY == 96)
            check(layout, branches)
            let subset = ["root": ["2", "4"]]
            layout.update(root: "root", children: subset, lanes: lane)
            check(layout, subset, fixed: before)
            branches["root"]?.append("21")
            branches["4"]?.append("4.10")
            branches["4.6"] = ["4.6.1"]
            layout.update(root: "root", children: branches, lanes: lane)
            precondition(layout.boxes.count == 52)
            check(layout, branches, fixed: before)
            let expanded = layout.boxes
            for i in 1...16 {
                branches[String(i), default: []].append("late-\(i)")
            }
            for i in 1...40 {
                branches[i == 1 ? "late-2" : "deep-\(i - 1)"] = ["deep-\(i)"]
            }
            layout.update(root: "root", children: branches, lanes: lane)
            check(layout, branches, fixed: expanded)
            layout.update(root: "other", children: [:], lanes: lane)
            check(layout, [:])
            precondition(layout.boxes.count == 1 && layout.links.isEmpty)
        }
        print("OK: 5 canvas widths, 49 initial nodes, fold/filter, 3 new nodes, positions stable")
        print("OK: 16 late branches, 40 deep levels, orthogonal edges, no intersections, root reset")
    }
}
