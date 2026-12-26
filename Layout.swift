import Foundation
import CoreGraphics

/// Coordinates and routed edges are assigned once per session. A filtered
/// projection hides slots without releasing them or changing their routes.
struct StableLayout {
    static let cardWidth: CGFloat = 254
    static let cardHeight: CGFloat = 68
    static let columnGap: CGFloat = 32
    private static let margin: CGFloat = 22
    private static let rowGap: CGFloat = 7
    private static let rootGap: CGFloat = 28
    private static let minWidth: CGFloat = 200

    private(set) var boxes: [String: CGRect] = [:]
    private(set) var links: [String: CGPath] = [:]
    private(set) var size: CGSize = .zero

    private struct Slot {
        let box: CGRect
        let lane: Int
        let incoming: CGPath?
    }

    private struct Lane {
        var count = 0
        // At most five different left edges, irrespective of tree depth.
        var lastBottom: [CGFloat: CGFloat] = [:]
        var tracks: [CGFloat: (start: CGFloat, end: CGFloat)] = [:]

        mutating func route(from parent: CGRect, to child: CGRect, isRoot: Bool) -> CGPath {
            let p = CGMutablePath()
            let rail: CGFloat
            if isRoot {
                rail = child.minX - StableLayout.columnGap / 2
                let y = parent.maxY + StableLayout.rootGap / 2
                let x = parent.midX
                let r = min(7, abs(x - rail) / 2)
                let dx = rail > x ? r : -r
                p.move(to: CGPoint(x: x, y: parent.maxY))
                if r > 0 {
                    p.addLine(to: CGPoint(x: x, y: y - r))
                    p.addQuadCurve(to: CGPoint(x: x + dx, y: y), control: CGPoint(x: x, y: y))
                    p.addLine(to: CGPoint(x: rail - dx, y: y))
                    p.addQuadCurve(to: CGPoint(x: rail, y: y + r), control: CGPoint(x: rail, y: y))
                }
            } else {
                // A late child can be separated from its parent by entire
                // branches. Route outside the widest intervening card.
                var clearX = child.minX
                for (x, bottom) in lastBottom where bottom > parent.maxY {
                    clearX = min(clearX, x)
                }
                if clearX >= parent.minX + 16 {
                    rail = parent.minX + 8
                    p.move(to: CGPoint(x: rail, y: parent.maxY))
                } else {
                    // Use a different port from the incoming edge. Neighbouring
                    // detours take separate tracks when room permits.
                    let y = parent.midY + 17
                    let edge = min(parent.minX, clearX)
                    let candidates = [edge - 6, edge - 10, edge - 13]
                    rail = candidates.first { tracks[$0]?.start == y }
                        ?? candidates.first { (tracks[$0]?.end ?? 0) < y }
                        ?? candidates.min { (tracks[$0]?.end ?? 0) < (tracks[$1]?.end ?? 0) }!
                    tracks[rail] = (y, child.midY)
                    p.move(to: CGPoint(x: parent.minX, y: y))
                    p.addLine(to: CGPoint(x: rail + 4, y: y))
                    p.addQuadCurve(to: CGPoint(x: rail, y: y + 4), control: CGPoint(x: rail, y: y))
                }
            }
            p.addLine(to: CGPoint(x: rail, y: child.midY - 5))
            p.addQuadCurve(to: CGPoint(x: rail + 5, y: child.midY),
                           control: CGPoint(x: rail, y: child.midY))
            p.addLine(to: CGPoint(x: child.minX, y: child.midY))
            return p
        }
    }

    private var slots: [String: Slot] = [:]
    private var columns: [Lane] = []
    private var session: String?

    mutating func update(root: String, children: [String: [String]], lanes: Int) {
        let strideX = Self.cardWidth + Self.columnGap
        let strideY = Self.cardHeight + Self.rowGap
        let direct = children[root] ?? []
        let limit = max(1, min(lanes, direct.count))
        if session != root {
            self = StableLayout()
            session = root
            let rect = CGRect(x: Self.margin + CGFloat(limit - 1) * strideX / 2, y: 0,
                              width: Self.cardWidth, height: Self.cardHeight)
            slots[root] = Slot(box: rect, lane: -1, incoming: nil)
        }
        while columns.count < limit { columns.append(Lane()) }

        // Depth-first within a branch, larger branches on the emptiest lane first.
        typealias Entry = (id: String, parent: String, depth: Int)
        var seen: Set<String> = [root]
        var groups: [(order: Int, nodes: [Entry])] = []
        for (order, head) in direct.enumerated() {
            var stack: [Entry] = [(head, root, 0)]
            var group: [Entry] = []
            while let entry = stack.popLast() {
                guard seen.insert(entry.id).inserted else { continue }
                group.append(entry)
                for child in (children[entry.id] ?? []).reversed() {
                    stack.append((child, entry.id, entry.depth + 1))
                }
            }
            if !group.isEmpty { groups.append((order, group)) }
        }
        groups.sort {
            if $0.nodes.count != $1.nodes.count { return $0.nodes.count > $1.nodes.count }
            return $0.order < $1.order
        }
        boxes = [root: slots[root]!.box]
        links.removeAll(keepingCapacity: true)
        var bottom = Self.cardHeight
        for group in groups {
            for entry in group.nodes {
                if slots[entry.id] == nil, let parent = slots[entry.parent] {
                    let lane = parent.lane >= 0 ? parent.lane :
                        columns.indices.min { columns[$0].count < columns[$1].count }!
                    let indent = min(CGFloat(entry.depth) * 16, Self.cardWidth - Self.minWidth)
                    let rect = CGRect(x: Self.margin + CGFloat(lane) * strideX + indent,
                                      y: Self.cardHeight + Self.rootGap + CGFloat(columns[lane].count) * strideY,
                                      width: Self.cardWidth - indent, height: Self.cardHeight)
                    let link = columns[lane].route(from: parent.box, to: rect, isRoot: entry.parent == root)
                    columns[lane].count += 1
                    columns[lane].lastBottom[rect.minX] = rect.maxY
                    slots[entry.id] = Slot(box: rect, lane: lane, incoming: link)
                }
                guard let slot = slots[entry.id] else { continue }
                boxes[entry.id] = slot.box
                links[entry.id] = slot.incoming
                bottom = max(bottom, slot.box.maxY)
            }
        }
        size = CGSize(width: CGFloat(columns.count - 1) * strideX + Self.cardWidth + Self.margin * 2,
                      height: bottom)
    }
}
