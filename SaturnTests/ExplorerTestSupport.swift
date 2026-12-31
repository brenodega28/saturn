import Foundation
import SaturnCore

extension ExplorerItemInfo {
    init(
        id: String, parentId: String?, part: String, level: ExplorerLevel, kind: String, kindLabel: String, tone: ExplorerTone, name: String,
        sub: String?, path: String?, line: Int?, files: [String], fileHashes: [String: String], notes: String, page: ExplorerPage,
        links: [ExplorerLink], updatedAt: Date, work: [ExplorerItemWork]
    ) {
        self.init(ExplorerItem(
            projectId: 1, id: id, parentId: parentId, part: part, level: level, kind: kind, kindLabel: kindLabel, tone: tone, name: name,
            sub: sub, path: path, line: line, files: files, fileHashes: fileHashes, notes: notes, page: page, links: links, updatedAt: updatedAt
        ), work: work)
    }
}

extension LiveExplorerRun {
    init(_ run: LiveExplorerRun) { self = run }
}
