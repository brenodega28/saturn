import AppKit
import Foundation
import SaturnCore
import SwiftUI
import Testing
@testable import Saturn

@MainActor
@Suite("Page activation", .serialized)
struct PageActivationTests {
    @Test func theOpenChatIsTheVisibleChat() async throws {
        try await withWorkspace { workspace, _ in
            workspace.showChatPage(1, inProjectID: 1)
            #expect(workspace.visibleChat()?.taskId == 1)
            #expect(workspace.visibleChat()?.projectId == 1)

            workspace.showChatPage(2, inProjectID: 1)
            #expect(workspace.visibleChat()?.taskId == 2)
        }
    }

    @Test func aDraftOrAProjectPageHidesTheChat() async throws {
        try await withWorkspace { workspace, project in
            workspace.showChatPage(1, inProjectID: 1)
            let draft = workspace.startNewDraft(in: project)
            #expect(draft != nil)
            #expect(workspace.visibleChat() == nil)

            workspace.showChatPage(1, inProjectID: 1)
            workspace.openProject(project, section: .chats)
            #expect(workspace.visibleChat() == nil)
        }
    }

    @Test func aChatOnAnotherMachineIsNotVisibleHere() async throws {
        try await withWorkspace { workspace, _ in
            workspace.app.pages.open(.chat(chatID: 1, project: ProjectRef(daemon: UUID(), id: 1)))
            #expect(workspace.visibleChat() == nil)
        }
    }

    @Test func activatingAChatOrDraftSelectsItInItsProject() async throws {
        try await withWorkspace { workspace, project in
            workspace.showChatPage(2, inProjectID: 1)
            #expect(workspace.chatSelections[1] == .request(2))
            #expect(workspace.selectedRequest(in: project)?.id == 2)
            #expect(workspace.app.selection == .project(workspace.ref(1)))
            #expect(workspace.app.lastProjectID == workspace.ref(1))

            workspace.startNewDraft(in: project)
            #expect(workspace.chatSelections[1] == .newRequest)
            #expect(workspace.selectedRequest(in: project) == nil)
        }
    }

    @Test func leavingAChatForAToolKeepsItSelected() async throws {
        try await withWorkspace { workspace, project in
            workspace.showChatPage(2, inProjectID: 1)
            workspace.open(.changes, in: project)
            #expect(workspace.app.mainScreen == .project(.changes))
            #expect(workspace.chatSelections[1] == .request(2))

            workspace.showChat(in: project)
            #expect(workspace.app.mainScreen == .chat)
            #expect(workspace.visibleChat()?.taskId == 2)
        }
    }

    @Test func activatingSettingsRemembersTheSection() async throws {
        try await withWorkspace { workspace, _ in
            workspace.app.pages.open(.project(workspace.ref(1), section: .settings(.accounts)))
            #expect(workspace.settingsSections[1] == .accounts)
        }
    }

    @Test(arguments: ReopenPath.allCases)
    func reopeningTheOpenChatShowsThatItClosed(_ path: ReopenPath) async throws {
        try await withWorkspace { workspace, project in
            let otherDraft = workspace.draftStore.createNewDraft(projectID: 2)
            workspace.showChatPage(1, inProjectID: 1)
            if path == .openDraft { workspace.openDraft(otherDraft) }
            let column = HostedColumn(project: project, workspace: workspace)
            try await Self.poll { column.composerPlaceholder?.hasPrefix("Message the Pilot") == true }
            let openHeight = column.transcriptHeight

            try await Self.close(1, in: workspace.connection)
            switch path {
            case .showChatPage: workspace.showChatPage(1, inProjectID: 1)
            case .showChatInProject: workspace.showChat(in: project)
            case .openDraft: workspace.openDraft(otherDraft)
            }

            try await Self.poll { column.composerPlaceholder == "Send a message to reopen…" }
            try await Self.poll { column.transcriptHeight >= openHeight + HostedColumn.closedBannerMinHeight }
        }
    }

    enum ReopenPath: CaseIterable {
        case showChatPage
        case showChatInProject
        case openDraft
    }

    private func withWorkspace(_ body: (DaemonWorkspace, Project) async throws -> Void) async throws {
        let keys = [MainPages.storageKey, "navigation.selection"]
        let saved = keys.map { AppDefaults.store.object(forKey: $0) }
        defer { for (key, value) in zip(keys, saved) { AppDefaults.store.set(value, forKey: key) } }
        let (app, connection) = try ChatSummaryCacheTests.app()
        try connection.replica.apply([Self.task(1), Self.task(2)], seq: 2)
        try await body(app.local, #require(app.local.openProjects.first))
    }

    private static func close(_ id: Int64, in connection: DaemonConnection) async throws {
        let revision = connection.revision
        try connection.replica.apply([task(id, closed: true)], seq: 3)
        try await poll { connection.revision != revision }
        try await Task.sleep(for: .milliseconds(300))
    }

    private static func task(_ id: Int64, closed: Bool = false) -> RowChange {
        let stamp = DBValue.text("2026-01-01 00:00:00.000")
        var row: [String: DBValue] = [
            "id": .integer(id), "projectId": .integer(1), "title": .text("Task \(id)"), "body": .text(""), "source": .text("chat"),
            "status": .text("running"), "kind": .text("task"), "createdAt": stamp, "updatedAt": stamp,
        ]
        if closed {
            row["closedAt"] = stamp
            row["closeReason"] = .text("done")
        }
        return RowChange(seq: closed ? 3 : 2, table: "task", op: .upsert, rowID: id, row: row)
    }

    private static func poll(_ isDone: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !isDone() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}

@MainActor
private struct HostedColumn {
    static let closedBannerMinHeight: CGFloat = 40

    private let window: NSWindow
    private let host: NSView

    init(project: Project, workspace: DaemonWorkspace) {
        let frame = CGRect(x: 0, y: 0, width: 900, height: 700)
        host = NSHostingView(rootView: ChatColumn(project: project).environment(workspace.app).environment(workspace))
        host.frame = frame
        window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
    }

    var composerPlaceholder: String? {
        laidOut(NSTextView.self).first?.accessibilityPlaceholderValue()
    }

    var transcriptHeight: CGFloat {
        laidOut(NSScrollView.self).first { !($0.documentView is NSTextView) }?.documentView?.frame.height ?? 0
    }

    private func laidOut<View: NSView>(_ type: View.Type) -> [View] {
        host.layoutSubtreeIfNeeded()
        return descendants(of: host).compactMap { $0 as? View }
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}
