import Foundation
@main struct SidebarOrderTests {
    static func main() {
        func item(_ id: String, _ time: Int, active: Int = 1, archived: Bool = false) -> Session {
            Session(id: id, title: id, project: "Project", cwd: "/", status: active > 0 ? "inProgress" : "completed",
                    archived: archived, active: active, count: 5, depth: 1, updatedAt: time)
        }
        let a = item("A", 20), b = item("B", 10)
        let first = SidebarOrder.running([b,a], after: [])
        assert(first == ["A","B"])
        let updated = item("B", 90, active: 4)
        assert(SidebarOrder.running([updated,a], after:first) == first)
        let next = SidebarOrder.running([item("C",100),updated,a,item("D",120,archived:true)], after:first)
        assert(next == ["A","B","C"])
        let done = item("A", 130, active:0)
        let hovered = SidebarOrder.refreshed([a,b], from:["B":updated,"A":done])
        assert(hovered.map(\.id) == first && hovered.map(\.active) == [0,4])
        assert(SidebarOrder.refreshed([a,b], from:["B":updated]) == [a,updated])
        assert(SidebarOrder.running([done,item("C",100),updated],after:next) == ["B","C"])
        print("PASS: initial order, updates, additions, archives, hover lock, completion")
    }
}
