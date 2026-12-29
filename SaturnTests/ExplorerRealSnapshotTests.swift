import Foundation
import SaturnCore
import Testing
@testable import Saturn

struct ExplorerRealSnapshotTests {
    private func load(_ name: String) throws -> ExplorerSnapshotInfo {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("tools/render-view/Sources/Tool/RealExplorer/\(name).json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ExplorerSnapshotInfo.self, from: Data(contentsOf: url))
    }

    @Test(arguments: ["django", "nextjs", "django-stale"])
    func realDaemonJSONDecodesAndLaysOut(name: String) throws {
        let snapshot = try load(name)
        #expect(!snapshot.items.isEmpty)
        let tree = ExplorerTree(snapshot: snapshot)
        let ids = Set(snapshot.items.map(\.id))
        for item in snapshot.items {
            #expect(!item.page.about.isEmpty)
            #expect(item.links.allSatisfy { ids.contains($0.to) })
            if let parent = item.parentId { #expect(ids.contains(parent)) }
        }
        for part in tree.parts {
            #expect(!tree.layout(part: part.name, filter: ExplorerFilter()).nodes.isEmpty)
        }
    }

    @Test func externalsAreNotParts() throws {
        let tree = ExplorerTree(snapshot: try load("django"))
        #expect(tree.parts.map(\.name) == ["accounts", "orders", "shop"])
    }

    @Test func outOfDateStateComesFromRealJSON() throws {
        #expect(ExplorerPageState.resolve(snapshot: try load("django-stale"), run: nil) == .outOfDate)
        #expect(ExplorerPageState.resolve(snapshot: try load("django"), run: nil) == .ready)
        #expect(ExplorerPageState.resolve(snapshot: try load("nextjs"), run: nil) == .ready)
    }

    @Test func workEntriesDriveTheStatusFromRealItems() throws {
        var snapshot = try load("nextjs")
        let index = try #require(snapshot.items.firstIndex { $0.id == "lib/cart/addToCart" })
        let older = ExplorerItemWork(taskId: 1, title: "Cart", status: .done, stage: "Done", change: .changed, at: Date(timeIntervalSince1970: 100))
        let newer = ExplorerItemWork(taskId: 2, title: "Cart v2", status: .running, stage: "Building", change: .changed, at: Date(timeIntervalSince1970: 200))
        snapshot.items[index].work = [older, newer]
        #expect(snapshot.items[index].latestWork?.taskId == 2)
        #expect(snapshot.items[index].changeLabel == "Changed in Task 2")
    }
}
