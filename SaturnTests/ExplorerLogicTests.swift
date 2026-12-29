import Foundation
import SaturnCore
import Testing
@testable import Saturn

struct ExplorerLogicTests {
    private func item(_ id: String, parent: String? = nil, level: ExplorerLevel, kind: String = "route", name: String, links: [String] = []) -> ExplorerItemInfo {
        ExplorerItemInfo(
            id: id, parentId: parent, part: "api", level: level, kind: kind, kindLabel: kind.uppercased(), tone: .accent, name: name, sub: nil,
            path: "app/\(name).py", line: 3, files: [], fileHashes: [:], notes: "", page: ExplorerPage(about: "", stats: [], sections: [], usedBy: [], storedIn: nil),
            links: links.map { ExplorerLink(to: $0, label: nil) }, updatedAt: .now, work: []
        )
    }

    private var snapshot: ExplorerSnapshotInfo {
        ExplorerSnapshotInfo(commit: "a", generatedAt: .now, model: nil, baseHead: "a", outOfDate: false, items: [
            item("api", level: .root, kind: "root", name: "api"),
            item("api/g1", parent: "api", level: .group, kind: "group", name: "orders"),
            item("api/g2", parent: "api", level: .group, kind: "group", name: "refunds"),
            item("api/g1/a", parent: "api/g1", level: .item, kind: "route", name: "list", links: ["api/db"]),
            item("api/g1/b", parent: "api/g1", level: .item, kind: "model", name: "Order"),
            item("api/g2/c", parent: "api/g2", level: .item, kind: "route", name: "refund", links: ["api/db"]),
            item("api/db", level: .external, kind: "external", name: "db"),
        ])
    }

    private func run(error: String? = nil) -> LiveExplorerRun {
        LiveExplorerRun(phase: .mapping, done: 1, total: 4, startedAt: .now, error: error)
    }

    @Test func stateSelection() {
        #expect(ExplorerPageState.resolve(snapshot: nil, run: nil) == .empty)
        if case .generating = ExplorerPageState.resolve(snapshot: snapshot, run: run()) {} else { Issue.record("expected generating") }
        #expect(ExplorerPageState.resolve(snapshot: snapshot, run: run(error: "boom")) == .failed("boom"))
        var stale = snapshot
        stale.outOfDate = true
        #expect(ExplorerPageState.resolve(snapshot: stale, run: nil) == .outOfDate)
        #expect(ExplorerPageState.resolve(snapshot: snapshot, run: nil) == .ready)
    }

    @Test func kindCountsAreDataDriven() {
        let tree = ExplorerTree(snapshot: snapshot)
        let counts = tree.kindCounts(in: "api", filter: ExplorerFilter())
        #expect(counts.map(\.kind) == ["route", "model"])
        #expect(counts.map(\.count) == [2, 1])
    }

    @Test func searchAndKindFilterNarrowLayout() {
        let tree = ExplorerTree(snapshot: snapshot)
        var filter = ExplorerFilter()
        filter.query = "refund"
        let ids = tree.layout(part: "api", filter: filter).nodes.map(\.id)
        #expect(ids.contains("api/g2/c"))
        #expect(!ids.contains("api/g1/a"))
        #expect(!ids.contains("api/g1"))
        filter = ExplorerFilter()
        filter.hiddenKinds = ["model"]
        #expect(!tree.layout(part: "api", filter: filter).nodes.map(\.id).contains("api/g1/b"))
    }

    @Test func layoutPlacesColumnsAndExternals() {
        let tree = ExplorerTree(snapshot: snapshot)
        let layout = tree.layout(part: "api", filter: ExplorerFilter())
        #expect(layout.node("api")?.frame.minX == ExplorerLayout.rootX)
        #expect(layout.node("api/g1")?.frame.minX == ExplorerLayout.groupX)
        #expect(layout.node("api/g1/a")?.frame.minX == ExplorerLayout.leafX)
        #expect(layout.node("api/db")?.frame.minX == ExplorerLayout.externalX)
        #expect(layout.edges.filter(\.isExternal).count == 2)
        let gap = layout.node("api/g1/b")!.frame.midY - layout.node("api/g1/a")!.frame.midY
        #expect(gap == ExplorerLayout.slot)
    }

    @Test func collapsedGroupHidesItsItems() {
        let tree = ExplorerTree(snapshot: snapshot)
        var filter = ExplorerFilter()
        filter.collapsedGroups = ["api/g1"]
        let ids = tree.layout(part: "api", filter: filter).nodes.map(\.id)
        #expect(ids.contains("api/g1"))
        #expect(!ids.contains("api/g1/a"))
    }

    @Test func askCommanderPrefill() {
        let route = item("x", level: .item, name: "refund")
        #expect(ExplorerAskCommander.prefill(for: route) == "About ROUTE refund (app/refund.py): ")
    }

    @Test func zoomClampsAndFits() {
        #expect(ExplorerZoom.zoomIn(1.6) == 1.6)
        #expect(ExplorerZoom.zoomOut(0.4) == 0.4)
        #expect(ExplorerZoom.percent(0.8) == "80%")
        #expect(ExplorerZoom.fit(content: CGSize(width: 1000, height: 500), in: CGSize(width: 500, height: 500)) == 0.5)
    }

    @Test func notesParseIntoBlocks() {
        let blocks = ExplorerNotesBlock.parse("Intro\n\n## Fields\n- `amount` - cents\n\n```\ncode()\n```")
        #expect(blocks == [.paragraph("Intro"), .heading("Fields"), .listItem(key: "amount", text: "cents"), .code("code()")])
    }
}
