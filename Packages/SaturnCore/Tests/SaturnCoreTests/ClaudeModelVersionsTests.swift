import Foundation
import Testing
@testable import SaturnCore

@Suite struct ClaudeModelTitleTests {
    @Test func fullIDsFormatAsFamilyAndVersion() {
        #expect(ModelCatalog.displayTitle(forFullID: "claude-opus-5-5") == "Opus 5.5")
        #expect(ModelCatalog.displayTitle(forFullID: "claude-fable-5-2") == "Fable 5.2")
        #expect(ModelCatalog.displayTitle(forFullID: "claude-haiku-5-5-20261201") == "Haiku 5.5")
        #expect(ModelCatalog.displayTitle(forFullID: "claude-sonnet-10-12") == "Sonnet 10.12")
    }

    @Test func unrecognisedIDsStayRaw() {
        #expect(ModelCatalog.displayTitle(forFullID: "claude-foo") == "claude-foo")
        #expect(ModelCatalog.displayTitle(forFullID: "claude-fake-1") == "claude-fake-1")
        #expect(ModelCatalog.displayTitle(forFullID: "claude-opus-5-x") == "claude-opus-5-x")
        #expect(ModelCatalog.displayTitle(forFullID: "gemini-4-5") == "gemini-4-5")
        #expect(ModelCatalog.title(for: "claude-foo") == "claude-foo")
    }

    @Test func defaultsListVersionedAliasesAndCurrentPinnedModels() {
        let claude = ModelCatalog.claude
        #expect(claude.models.map(\.id) == ["opus", "sonnet", "haiku", "fable"])
        #expect(claude.models.map(\.title) == ["Opus 5.5", "Sonnet 5.5", "Haiku 5.5", "Fable 5.2"])
        #expect(claude.models.map(\.detail) == ["Best plans and specs", "Faster, good for small changes", "Quick questions only", "Newest, most capable"])
        #expect(claude.pinned.map(\.id) == ["claude-fable-5-2", "claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5"])
        #expect(claude.pinned.map(\.title) == ["Fable 5.2", "Opus 5.5", "Sonnet 5.5", "Haiku 5.5"])
        #expect(claude.pinned.allSatisfy { $0.detail == "Pinned" })
        #expect(!ModelCatalog.knownModels.contains("claude-fable-5-1"))
        #expect(ModelCatalog.title(for: "opus") == "Opus 5.5")
        #expect(ModelCatalog.title(for: "claude-sonnet-5-5") == "Sonnet 5.5")
    }

    @Test func observedVersionsOverrideOnlyTheirAlias() {
        let providers = ModelCatalog.providers(antigravityModels: nil, claudeAliasVersions: ["opus": "claude-opus-5-6"])
        #expect(ModelCatalog.resolvedAliasVersions(["opus": "claude-opus-5-6"]) == [
            "opus": "claude-opus-5-6", "sonnet": "claude-sonnet-5-5", "haiku": "claude-haiku-5-5", "fable": "claude-fable-5-2",
        ])
        #expect(ModelCatalog.title(for: "opus", in: providers) == "Opus 5.6")
        #expect(ModelCatalog.title(for: "sonnet", in: providers) == "Sonnet 5.5")
        #expect(ModelCatalog.option(for: "opus", in: providers)?.id == "opus")
        #expect(ModelCatalog.claude(aliasVersions: ["haiku": "claude-foo"]).models.first { $0.id == "haiku" }?.title == "claude-foo")
    }

    @Test func searchMatchesAliasFullIDAndVersionedTitle() {
        #expect(ModelCatalog.suggestions(matching: "opus").prefix(2) == ["opus", "claude-opus-5-5"])
        #expect(ModelCatalog.suggestions(matching: "5.5").contains("opus"))
        #expect(ModelCatalog.suggestions(matching: "claude-opus-5-5").first == "claude-opus-5-5")
        for query in ["opus", "5.5", "claude-opus-5-5", "Opus 5.5"] {
            let ids = ModelPickerSearch.rows(
                providers: ModelCatalog.providers, tab: .provider(ModelCatalog.claudeProviderID), query: query,
                favorites: [], expandedPinnedProviderIDs: [], currentSelection: "opus"
            ).compactMap { row -> String? in
                if case .model(let entry) = row { return entry.id }
                return nil
            }
            #expect(ids.contains { $0 == "opus" || $0 == "claude-opus-5-5" }, "\(query) finds Opus")
        }
    }

    @Test func liveStateCarriesObservedVersionsAndOmitsThemWhenEmpty() throws {
        var live = LiveState()
        let empty = String(decoding: try ProtocolMessage.encode(.live(live)), as: UTF8.self)
        #expect(!empty.contains("claudeModelVersions"))

        live.claudeModelVersions = ["opus": "claude-opus-5-6"]
        let data = try ProtocolMessage.encode(.live(live))
        #expect(String(decoding: data, as: UTF8.self).contains(#""claudeModelVersions":{"opus":"claude-opus-5-6"}"#))
        guard case .live(let decoded) = try ProtocolMessage.decode(data) else {
            Issue.record("Expected a live message")
            return
        }
        #expect(decoded.claudeModelVersions == ["opus": "claude-opus-5-6"])

        let older = try ProtocolMessage.decoder.decode(LiveState.self, from: Data("{}".utf8))
        #expect(older.claudeModelVersions == nil)
    }
}

@MainActor
@Suite(.serialized) struct ClaudeModelRecordingTests {
    @Test func aliasSessionRecordsTheModelItsInitReports() async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        try "claude-opus-5-6".write(to: harness.bin.appending(path: "init-model"), atomically: true, encoding: .utf8)
        var published: [[String: String]] = []
        harness.runtime.onClaudeModelVersionsChange = { published.append($0) }

        let session = try await harness.runtime.spawn(in: harness.project, name: "Dev 1", model: .opus, task: "Add a line", git: harness.repo.git)
        try await waitUntil { session.agent.status == .idle }

        #expect(harness.runtime.claudeModelVersions == ["opus": "claude-opus-5-6"])
        #expect(published == [["opus": "claude-opus-5-6"]])
        #expect(ModelCatalog.title(for: "opus", in: harness.runtime.modelProviders) == "Opus 5.6")
    }

    @Test func onlyAliasLaunchesWithClaudeIDsAreRecorded() async throws {
        let harness = try await AgentHarness.make()
        defer { harness.cleanUp() }
        harness.runtime.recordClaudeModel("claude-opus-5-6", launchedWith: "claude-opus-5-5")
        harness.runtime.recordClaudeModel("gemini-4-neon", launchedWith: "opus")
        harness.runtime.recordClaudeModel("claude-sonnet-5-6", launchedWith: "sonnet")
        #expect(harness.runtime.claudeModelVersions == ["sonnet": "claude-sonnet-5-6"])
        harness.runtime.restoreClaudeModelVersions(["opus": "claude-opus-5-6", "agy:x": "claude-x", "haiku": "gemini"])
        #expect(harness.runtime.claudeModelVersions == ["opus": "claude-opus-5-6"])
    }
}

@MainActor
@Suite(.serialized) struct ClaudeModelVersionsDaemonTests {
    @Test func observedVersionReachesClientsAndSurvivesARestart() async throws {
        var h = try await DaemonHarness.make(mode: "normal")
        try "claude-opus-5-6".write(to: h.bin.appending(path: "init-model"), atomically: true, encoding: .utf8)
        let client = try await h.connectedClient()
        let connection = DaemonConnection(client: client, replica: try #require(client.replica))
        let project = try await connection.send(ProjectCommands.Open(path: h.repo.root.path))
        #expect(client.live.claudeModelVersions == nil)

        _ = try await connection.send(AgentCommands.Spawn(
            projectID: project.id!, kind: .builder, count: 1, name: "Dev", model: "opus", skills: [], pinned: false, task: "Add a world line"
        ))
        try await waitUntil(timeout: .seconds(20)) { client.live.claudeModelVersions == ["opus": "claude-opus-5-6"] }
        #expect(DaemonFiles.loadSettings(paths: h.paths)?.claudeModelVersions == ["opus": "claude-opus-5-6"])
        connection.stop()

        h = try await h.restarted()
        #expect(h.host.runtime.claudeModelVersions == ["opus": "claude-opus-5-6"])
        let restartedClient = try await h.connectedClient("b")
        try await waitUntil { restartedClient.live.claudeModelVersions == ["opus": "claude-opus-5-6"] }
        #expect(ModelCatalog.title(
            for: "opus", in: ModelCatalog.providers(antigravityModels: nil, claudeAliasVersions: restartedClient.live.claudeModelVersions ?? [:])
        ) == "Opus 5.6")
        restartedClient.stop()
        await h.cleanUp()
    }
}
