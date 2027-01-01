import AppKit
import Foundation
import SaturnCore
import SwiftUI
import Testing
@testable import Saturn

extension PageActivationTests {
    @MainActor
    @Suite("Project navigation")
    struct ProjectNavigation {
        @Test func eachToolKeepsItsTitleAndSymbol() {
            let tools = MainTool.allCases.prefix(5)
            #expect(tools.map(\.rawValue) == ["changes", "agents", "code", "usage", "settings"])
            #expect(tools.map(\.title) == ["Changes", "Agents", "Code", "Usage", "Settings"])
            #expect(tools.map(\.systemImage) == [
                "plus.forwardslash.minus", "person.2", "chevron.left.forwardslash.chevron.right", "chart.bar", "gearshape",
            ])
        }

        @Test(arguments: [
            ToolCommand(tool: .changes, shortcut: "⌥⌘1", needsProject: true, screen: .project(.changes)),
            ToolCommand(tool: .agents, shortcut: "⌥⌘2", needsProject: true, screen: .project(.agents)),
            ToolCommand(tool: .code, shortcut: "⌥⌘3", needsProject: true, screen: .project(.source)),
            ToolCommand(tool: .usage, shortcut: "⌥⌘4", needsProject: false, screen: .tool(.usage)),
            ToolCommand(tool: .settings, shortcut: "⌥⌘5", needsProject: true, screen: .project(.settings)),
        ])
        func theViewMenuOpensEachTool(_ expected: ToolCommand) async throws {
            let command = try #require(CommandRegistry.shared.command("view.tool.\(expected.tool.rawValue)"))
            #expect(command.title == expected.tool.title)
            #expect(command.shortcut?.displayString == expected.shortcut)
            try await withApp { app, _ in
                let context = CommandContext(model: app, openWindow: nil)
                #expect(command.isEnabled(context))
                command.perform(context)
                #expect(app.mainScreen == expected.screen)
                #expect(command.isChecked?(context) == true)
            }
            try await withApp(hasProject: false) { app, _ in
                #expect(command.isEnabled(CommandContext(model: app, openWindow: nil)) != expected.needsProject)
            }
        }

        @Test(arguments: [
            PaletteChoice(query: "Chat", rowsBefore: 2, screen: .chat),
            PaletteChoice(query: "Agents", rowsBefore: 2, screen: .project(.agents)),
            PaletteChoice(query: "Changes", rowsBefore: 0, screen: .project(.changes)),
            PaletteChoice(query: "Source", rowsBefore: 0, screen: .project(.source)),
            PaletteChoice(query: "Code", rowsBefore: 1, screen: .project(.source)),
            PaletteChoice(query: "Settings", rowsBefore: 0, screen: .project(.settings)),
        ])
        func thePaletteFindsEachSection(_ choice: PaletteChoice) async throws {
            try await expectLanding(choice)
        }

        @Test(arguments: [
            PaletteChoice(query: "t", rowsBefore: 8, screen: .chat),
            PaletteChoice(query: "t", rowsBefore: 9, screen: .project(.agents)),
            PaletteChoice(query: "s", rowsBefore: 5, screen: .project(.agents)),
            PaletteChoice(query: "s", rowsBefore: 6, screen: .project(.changes)),
            PaletteChoice(query: "s", rowsBefore: 7, screen: .project(.source)),
            PaletteChoice(query: "s", rowsBefore: 8, screen: .project(.settings)),
        ])
        func thePaletteListsSectionsInOrder(_ choice: PaletteChoice) async throws {
            try await expectLanding(choice)
        }

        @Test func approvePinsOpensChanges() async throws {
            try await withApp { app, _ in
                let stamp = DBValue.text("2026-01-01 00:00:00.000")
                try app.local.connection.replica.apply([
                    RowChange(seq: 3, table: "run", op: .upsert, rowID: 7, row: [
                        "id": .integer(7), "projectId": .integer(1), "taskId": .integer(1), "workflow": .text("delivery"),
                        "status": .text("succeeded"), "startedAt": stamp, "endedAt": stamp,
                    ]),
                    RowChange(seq: 3, table: "pin", op: .upsert, rowID: 8, row: [
                        "id": .integer(8), "runId": .integer(7), "file": .text("main.swift"), "startLine": .integer(1), "endLine": .integer(1),
                        "title": .text("Check this"), "explanation": .text(""), "status": .text("open"), "createdAt": stamp, "updatedAt": stamp,
                    ]),
                ], seq: 3)
                app.open(.usage)
                try await HostedPalette(app: app).choose("Approve pins", rowsBefore: 0)
                #expect(app.mainScreen == .project(.changes))
            }
        }

        @Test func codeLinksShowTheSourceSectionInTheOpenProjectPage() async throws {
            try await withApp { app, project in
                let workspace = app.local
                workspace.open(.settings, in: project)
                let page = app.activePage?.id
                workspace.showChatPage(nil, inProjectID: 1)
                #expect(app.mainScreen == .chat)

                workspace.revealInCode("main.swift", in: project)
                #expect(app.mainScreen == .project(.source))
                #expect(app.activePage?.id == page)

                workspace.open(.changes, in: project)
                #expect(app.mainScreen == .project(.changes))
                #expect(app.activePage?.id == page)

                #expect(workspace.openCodeFile("other.swift", cwd: project.path, projectID: 1))
                #expect(app.mainScreen == .project(.source))
                #expect(app.activePage?.id == page)
                try await poll { workspace.codeBrowser(for: project).activePath == "other.swift" }
            }
        }

        @Test func aMissingCodeFileLeavesThePageAlone() async throws {
            try await withApp { app, project in
                app.local.open(.changes, in: project)
                #expect(!app.local.openCodeFile("missing.swift", cwd: project.path, projectID: 1))
                #expect(app.mainScreen == .project(.changes))
            }
        }

        struct ToolCommand {
            let tool: MainTool
            let shortcut: String
            let needsProject: Bool
            let screen: MainScreen
        }

        struct PaletteChoice {
            let query: String
            let rowsBefore: Int
            let screen: MainScreen
        }

        private static var appsWithBackgroundReads: [AppModel] = []

        private func expectLanding(_ choice: PaletteChoice) async throws {
            try await withApp { app, _ in
                app.open(.usage)
                try await HostedPalette(app: app).choose(choice.query, rowsBefore: choice.rowsBefore)
                #expect(app.mainScreen == choice.screen)
            }
        }

        private func withApp(hasProject: Bool = true, _ body: (AppModel, Project) async throws -> Void) async throws {
            let keys = [MainPages.storageKey, "navigation.selection"]
            let saved = keys.map { AppDefaults.store.object(forKey: $0) }
            defer { for (key, value) in zip(keys, saved) { AppDefaults.store.set(value, forKey: key) } }
            let folder = FileManager.default.temporaryDirectory.appending(path: "project-navigation-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            for name in ["main.swift", "other.swift"] {
                try Data("let answer = 42\n".utf8).write(to: folder.appending(path: name))
            }

            let (app, connection) = try ChatSummaryCacheTests.app()
            Self.appsWithBackgroundReads.append(app)
            let project = try #require(app.local.openProjects.first)
            try connection.replica.apply([Self.row(folder: folder, isOpen: hasProject)], seq: 2)
            try await poll { hasProject ? app.local.openProjects.first?.name == "Demo" : app.local.openProjects.isEmpty }
            try await body(app, app.local.openProjects.first ?? project)
        }

        private static func row(folder: URL, isOpen: Bool) -> RowChange {
            let stamp = DBValue.text("2026-01-01 00:00:00.000")
            return RowChange(seq: 2, table: "project", op: .upsert, rowID: 1, row: [
                "id": .integer(1), "name": .text("Demo"), "path": .text(folder.path), "isOpen": .integer(isOpen ? 1 : 0),
                "createdAt": stamp, "lastOpenedAt": stamp,
            ])
        }
    }
}

@MainActor
private func poll(_ isDone: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(10)
    while !isDone() {
        try #require(ContinuousClock.now < deadline)
        try await Task.sleep(for: .milliseconds(20))
    }
}

@MainActor
private struct HostedPalette {
    let app: AppModel
    private let window: NSWindow
    private let host: NSView

    init(app: AppModel) {
        self.app = app
        app.openPalette()
        let frame = CGRect(x: 0, y: 0, width: 900, height: 700)
        host = NSHostingView(rootView: CommandPalette().environment(app))
        host.frame = frame
        window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
    }

    func choose(_ query: String, rowsBefore: Int) async throws {
        try await poll { searchField != nil }
        let field = try #require(searchField)
        window.makeFirstResponder(field)
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.insertText(query, replacementRange: NSRange(location: 0, length: 0))
        try await settle()
        for _ in 0..<rowsBefore {
            press(NSDownArrowFunctionKey, code: 125)
            try await settle()
        }
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await poll { !app.isPalettePresented }
    }

    private func press(_ key: Int, code: UInt16) {
        let characters = String(UnicodeScalar(key)!)
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
        )
        if let event { window.sendEvent(event) }
    }

    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(60))
        host.layoutSubtreeIfNeeded()
    }

    private var searchField: NSTextField? {
        host.layoutSubtreeIfNeeded()
        return descendants(of: host).lazy.compactMap { $0 as? NSTextField }.first { $0.isEditable }
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}
