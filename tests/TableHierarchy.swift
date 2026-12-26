import Foundation

@main struct TableHierarchyTests {
    static func node(_ id: String, _ parent: String?, _ total: Int) -> Agent {
        Agent(id: id, name: id, model: "", effort: "", path: "/no-inference", status: "inProgress",
              task: "", activity: "", parentId: parent, startedAt: total, createdAt: 1, updatedAt: 1,
              endedAt: nil, durationMs: nil, total: total, input: nil, output: nil, cached: nil,
              reasoning: nil, context: nil, window: nil, calls: nil, turns: nil, rate: nil, events: [])
    }
    static func main() {
        let nodes = [node("A0", "A", 8), node("A", "root", 3), node("root", nil, 2),
                     node("B", "root", 7), node("A1", "A", 20), node("B0", "B", 99),
                     node("deep", "A0", 333), node("B1", "B", 99)]
        func tree(_ order: [KeyPathComparator<AgentMetricRow>]) -> AgentMetricRow {
            let rows = AgentMetricRow.hierarchy(nodes, now: 500, order: order)
            precondition(rows.count == 1 && rows.first?.id == "root")
            return rows[0]
        }
        let natural = tree([])
        precondition(natural.children.map(\.id) == ["A","B"])
        precondition(natural.children[0].children[0].children[0].id == "deep")
        let sorted = tree([KeyPathComparator(\.total, order: .reverse)])
        precondition(sorted.children.map(\.id) == ["B","A"])
        precondition(sorted.children[0].children.map(\.id) == ["B0","B1"])
        precondition(sorted.children[1].children.map(\.id) == ["A1","A0"])
        precondition(sorted.children[1].children[1].children[0].id == "deep")
        precondition(tree([]).children.map(\.id) == ["A","B"])
        precondition(tree([KeyPathComparator(\.elapsed)]).children.map(\.id) == ["B","A"])
        print("Table hierarchy passed")
    }
}
