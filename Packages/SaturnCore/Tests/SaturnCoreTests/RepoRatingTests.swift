import Foundation
import GRDB
import Testing
@testable import SaturnCore

@Suite struct RepoScoreTests {
    func categories(_ points: [Int]) -> [RatedCategory] {
        zip(RepoRubric.categories, points).map { RatedCategory(id: $0.id, name: $0.name, points: $1, max: $0.max) }
    }

    @Test func theRubricIsSixFixedCategoriesWorthOneHundred() {
        #expect(RepoRubric.categories.map(\.id) == ["instructions", "tests", "build", "types", "structure", "tooling"])
        #expect(RepoRubric.categories.map(\.name) == ["Instructions and docs", "Tests", "Build and run", "Type safety", "Code structure", "Agent tooling"])
        #expect(RepoRubric.categories.map(\.max) == [20, 20, 15, 15, 15, 15])
        #expect(RepoRubric.categories.map(\.max).reduce(0, +) == RepoRubric.maxScore)
    }

    @Test func bandsFollowTheThresholds() {
        #expect([100, 85].map { RatingBand(score: $0) } == [.excellent, .excellent])
        #expect([84, 70].map { RatingBand(score: $0) } == [.good, .good])
        #expect([69, 40].map { RatingBand(score: $0) } == [.fair, .fair])
        #expect([39, 0].map { RatingBand(score: $0) } == [.hard, .hard])
        #expect(RatingBand.allCases.map(\.title) == ["Excellent", "Good", "Fair", "Hard for agents"])
        #expect(RatingBand(title: "Hard for agents") == .hard)
    }

    @Test func theScoreIsTheSumAndTheDeltaNeedsAPreviousRating() {
        #expect(RepoScore.score(categories([15, 12, 15, 9, 11, 10])) == 72)
        #expect(RepoScore.delta(score: 72, previous: nil) == nil)
        #expect(RepoScore.delta(score: 72, previous: 58) == 14)
        #expect(RepoScore.delta(score: 50, previous: 58) == -8)
    }

    @Test func pickedFixesRaiseEachCategoryUpToItsMaximumAndTheTotalUpTo100() {
        let rated = categories([15, 12, 15, 9, 11, 10])
        let fixes = [("tests", 6), ("types", 5), ("tests", 4), ("build", 3), ("tooling", 2)].map { (category: $0.0, points: $0.1) }
        let all = RepoScore.project(categories: rated, fixes: fixes, picked: [true, true, true, true, true])
        #expect(all.gains == ["tests": 8, "types": 5, "tooling": 2])
        #expect(all.potential == 87 && all.pickedCount == 5)

        let some = RepoScore.project(categories: rated, fixes: fixes, picked: [true, false, false, false, false])
        #expect(some.gains == ["tests": 6] && some.potential == 78 && some.pickedCount == 1)
        #expect(RepoScore.project(categories: rated, fixes: fixes, picked: [false, false, false, false, false]).potential == 72)

        let nearlyFull = categories([20, 19, 15, 15, 15, 14])
        let capped = RepoScore.project(categories: nearlyFull, fixes: [(category: "tests", points: 1), (category: "tooling", points: 1)], picked: [true, true])
        #expect(capped.score == 98 && capped.potential == 100)
    }

    @Test func fixesAreOrderedByPointsKeepingTiesInOrder() {
        let ordered = RepoScore.ordered([("a", 2), ("b", 6), ("c", 2), ("d", 9)], points: \.1).map(\.0)
        #expect(ordered == ["d", "b", "a", "c"])
    }
}

@Suite struct RepoRatingDraftTests {
    static let valid: JSONValue = .object([
        "categories": .array([
            ("instructions", 15), ("tests", 12), ("build", 15), ("types", 9), ("structure", 11), ("tooling", 10),
        ].map { .object(["id": .string($0.0), "points": .number(Double($0.1))]) }),
        "fixes": .array([
            fix("env", category: "instructions", points: 3),
            fix("tests", category: "tests", points: 6),
            fix("strict", category: "types", points: 5),
        ]),
        "report": .string("# Agent readiness: 72/100 · Good"),
        "summary": .string("Agents can do most work here."),
    ])

    static func fix(_ id: String, category: String, points: Int, prompt: String = "Do it.") -> JSONValue {
        .object([
            "id": .string(id), "title": .string("Fix \(id)"), "detail": .string("Why"), "category": .string(category),
            "points": .number(Double(points)), "effort": .string("~10 min"), "where": .string("Makefile"), "prompt": .string(prompt),
        ])
    }

    func draft(_ arguments: JSONValue = valid) throws -> RepoRatingDraft {
        guard case .repoRating(let draft) = try HandoffTool.postRepoRating.decode(arguments) else { throw HandoffError.missing("rating") }
        return draft
    }

    func changing(_ change: (inout [String: JSONValue]) -> Void) -> JSONValue {
        guard case .object(var arguments) = Self.valid else { return Self.valid }
        change(&arguments)
        return .object(arguments)
    }

    @Test func aValidRatingDecodesAndHasNoErrors() throws {
        let draft = try draft()
        #expect(draft.validate() == [])
        #expect(draft.ratedCategories.map(\.points) == [15, 12, 15, 9, 11, 10])
        #expect(draft.orderedFixes.map(\.id) == ["tests", "strict", "env"])
        #expect(draft.fixes.first?.where == "Makefile")
        #expect(HandoffTool.postRepoRating.inputSchema["required"] == .array(["categories", "fixes", "report", "summary"].map(JSONValue.string)))
        #expect(HandoffTool.postRepoRating.qualifiedName == "mcp__saturn__post_repo_rating")
    }

    @Test func validationRejectsBadCategoriesPointsAndFixesReadably() throws {
        let bad = try draft(changing {
            $0["categories"] = .array([
                ("instructions", 21), ("tests", -1), ("build", 15), ("types", 9), ("speed", 5), ("tests", 3),
            ].map { .object(["id": .string($0.0), "points": .number(Double($0.1))]) })
            $0["fixes"] = .array([
                Self.fix("docs", category: "instructions", points: 1),
                Self.fix("more-types", category: "types", points: 7),
                Self.fix("blank", category: "build", points: 1, prompt: "  "),
                Self.fix("dup", category: "types", points: 1),
                Self.fix("dup", category: "types", points: 1),
                Self.fix("fast", category: "speed", points: 1),
            ])
            $0["report"] = .string(" ")
        })
        #expect(bad.validate() == [
            "category “instructions”: 21 points is outside 0…20",
            "category “tests”: -1 points is outside 0…20",
            "category “speed” isn’t one of instructions, tests, build, types, structure, tooling",
            "category “tests” is listed more than once",
            "categories must list all six; missing structure, tooling",
            "report can’t be empty",
            "fix “docs”: 1 points is more than the 0 that “instructions” is missing (21/20)",
            "fix “more-types”: 7 points is more than the 6 that “types” is missing (9/15)",
            "fix “blank”: needs a prompt a fresh Commander chat can act on alone",
            "fix “blank”: 1 points is more than the 0 that “build” is missing (15/15)",
            "fix id “dup” is used more than once",
            "fix “fast”: category “speed” isn’t one of instructions, tests, build, types, structure, tooling",
        ])
    }

    @Test func aMalformedRatingIsAReadableToolError() {
        do {
            _ = try HandoffTool.postRepoRating.decode(changing { $0["categories"] = .string("all good") })
            Issue.record("a string categories field decoded")
        } catch {
            #expect(error.localizedDescription.hasPrefix("The rating isn’t valid: categories:"))
            #expect(error.localizedDescription.hasSuffix("Fix it and call post_repo_rating again."))
        }
    }
}

@MainActor
@Suite(.serialized) struct RepoRatingFlowTests {
    typealias Setup = RunDriverTests.Setup

    func makeChat() async throws -> (Setup, ChatSession) {
        let setup = try await RunDriverTests().makeSetup()
        return (setup, ChatSession(runtime: setup.harness.runtime, engine: setup.engine, driver: setup.driver))
    }

    func cards(_ setup: Setup, _ chat: Chat) -> [ChatMessage] {
        ((try? setup.harness.database.chatMessages(taskId: chat.id!)) ?? []).filter { $0.kind == .repoRating }
    }

    func ratings(_ setup: Setup) throws -> [RepoRating] {
        try setup.harness.database.writer.read { db in
            try RepoRating.filter(RepoRating.Columns.projectId == setup.project.id!).order(RepoRating.Columns.createdAt, Column("id")).fetchAll(db)
        }
    }

    func rate(_ setup: Setup, _ owner: ChatSession) async throws -> (Chat, RepoRatingPayload) {
        let chat = try await owner.createRequest("/rate-repo", in: setup.project)
        try await waitUntil(timeout: .seconds(20)) { !cards(setup, chat).isEmpty }
        return (chat, try #require(cards(setup, chat).last?.repoRating))
    }

    func gitOutput(_ setup: Setup, _ arguments: [String]) async throws -> String {
        try await setup.harness.repo.git.run(arguments, in: setup.project.url).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @Test func rateRepoRunsTheBundledSkillAndPostsACardWithoutWritingToTheRepo() async throws {
        let (setup, owner) = try await makeChat()
        defer { setup.harness.cleanUp() }
        let before = try await gitOutput(setup, ["status", "--porcelain"])

        let (chat, card) = try await rate(setup, owner)

        #expect(card.score == 72 && card.band == "Good" && card.previous == nil && card.delta == nil)
        #expect(card.score == card.categories.map(\.points).reduce(0, +))
        #expect(card.categories.allSatisfy { (0...$0.max).contains($0.points) })
        #expect(card.categories.map(\.name) == RepoRubric.categories.map(\.name))
        #expect(card.fixes.map(\.id) == ["tests", "strict", "env"])
        #expect(card.fixes.map(\.points) == [6, 5, 3])
        #expect(card.branch == (try await gitOutput(setup, ["rev-parse", "--abbrev-ref", "HEAD"])))
        #expect(card.commit == (try await gitOutput(setup, ["rev-parse", "HEAD"])))
        #expect(card.durationSeconds >= 0 && card.started.isEmpty)
        #expect(card.summary == "Agents can do most work here.")
        #expect(try await gitOutput(setup, ["status", "--porcelain"]) == before)

        let messages = try setup.harness.database.chatMessages(taskId: chat.id!)
        #expect(messages.first?.kind == .user && messages.first?.text == "/rate-repo")
        let launch = try #require(setup.harness.launches().last)
        let plugin = SaturnSkills.pluginDirectory(paths: setup.harness.runtime.paths)
        #expect(launch.contains("--plugin-dir \(plugin.path)"))
        #expect(launch.contains("--setting-sources project"))
        #expect(FileManager.default.fileExists(atPath: plugin.appending(path: ".claude-plugin/plugin.json").path))
        let skill = try String(contentsOf: plugin.appending(path: "skills/rate-repo/SKILL.md"), encoding: .utf8)
        #expect(skill.hasPrefix("---\nname: rate-repo\n"))
        #expect(skill.contains("mcp__saturn__post_repo_rating"))
        let chatOwner = try #require(try setup.harness.database.chatOwner(taskId: chat.id!))
        let transcript = try String(contentsOf: setup.harness.runtime.paths.transcript(chatOwner.id!), encoding: .utf8)
        #expect(transcript.contains("/saturn:rate-repo"))

        let rating = try #require(try setup.harness.database.repoRating(id: card.ratingId))
        #expect(rating.report.hasPrefix("# Agent readiness: 72/100"))
        #expect(rating.fixes.map(\.prompt).first == "FIX-TESTS Add a make test target that runs every suite.")
    }

    @Test func theCardTextIsExactlyTheWebContract() async throws {
        let (setup, owner) = try await makeChat()
        defer { setup.harness.cleanUp() }
        let (chat, card) = try await rate(setup, owner)
        let text = try #require(cards(setup, chat).last?.text)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])

        #expect(Set(object.keys) == ["ratingId", "score", "band", "previous", "branch", "commit", "createdAt", "durationSeconds", "summary", "categories", "fixes", "started"])
        #expect(object["previous"] is NSNull)
        let created = try #require(object["createdAt"] as? String)
        #expect((try? Date(created, strategy: .iso8601)) != nil)
        let fixes = try #require(object["fixes"] as? [[String: Any]])
        #expect(Set(fixes[0].keys) == ["id", "title", "detail", "category", "points", "effort", "where"])
        let categories = try #require(object["categories"] as? [[String: Any]])
        #expect(Set(categories[0].keys) == ["id", "name", "points", "max"])
        #expect(object["ratingId"] as? Int == Int(card.ratingId))
    }

    @Test func reratingPostsSlashRateRepoInTheSameChatAndShowsTheDelta() async throws {
        let (setup, owner) = try await makeChat()
        defer { setup.harness.cleanUp() }
        let (chat, first) = try await rate(setup, owner)
        let session = try #require(owner.ownerSession(for: chat))
        try await waitUntil { !session.isRunning }
        let better = ##"{"categories":[{"id":"instructions","points":18},{"id":"tests","points":18},{"id":"build","points":15},{"id":"types","points":9},{"id":"structure","points":11},{"id":"tooling","points":15}],"fixes":[],"report":"# Better","summary":"Better."}"##
        try better.write(to: setup.harness.bin.appending(path: "rating.json"), atomically: true, encoding: .utf8)

        try await owner.rerateRepo(in: chat, project: setup.project)
        try await waitUntil(timeout: .seconds(20)) { cards(setup, chat).count == 2 }

        let second = try #require(cards(setup, chat).last?.repoRating)
        #expect(second.score == 86 && second.band == "Excellent")
        #expect(second.previous == PreviousRating(score: first.score, createdAt: first.createdAt))
        #expect(second.delta == 14)
        let users = try setup.harness.database.chatMessages(taskId: chat.id!).filter { $0.kind == .user }.map(\.text)
        #expect(users == ["/rate-repo", "/rate-repo"])
        #expect(try ratings(setup).map(\.score) == [72, 86])
    }

    @Test func startFixChatsOpensOneChatPerFixWithItsPromptAndMarksThemStarted() async throws {
        let (setup, owner) = try await makeChat()
        defer { setup.harness.cleanUp() }
        let (chat, card) = try await rate(setup, owner)
        let before = try setup.harness.database.chats(projectId: setup.project.id!).count

        let one = try await owner.startFixChats(ratingId: card.ratingId, fixIds: ["tests"])
        #expect(one.count == 1)
        #expect(try setup.harness.database.chats(projectId: setup.project.id!).count == before + 1)
        let first = try setup.harness.database.chatMessages(taskId: one[0])
        #expect(first.first?.kind == .user)
        #expect(first.first?.text == "FIX-TESTS Add a make test target that runs every suite.")
        let fix = try #require(try setup.harness.database.task(id: one[0]))
        #expect(fix.planMode == .vibe && fix.autoMerge && fix.grillLevel == .standard)
        #expect(fix.parentChatId == (chat.isMainChat ? chat.id : try setup.harness.database.ensureMainChat(projectId: setup.project.id!).id))

        let again = try await owner.startFixChats(ratingId: card.ratingId, fixIds: ["tests"])
        #expect(again == one)

        let two = try await owner.startFixChats(ratingId: card.ratingId, fixIds: ["strict", "env"])
        #expect(two.count == 2 && Set(two).isDisjoint(with: one))
        #expect(try setup.harness.database.chatMessages(taskId: two[1]).first?.text == "FIX-ENV Document every environment variable in AGENTS.md.")
        #expect(try setup.harness.database.chats(projectId: setup.project.id!).count == before + 3)

        let updated = try #require(cards(setup, chat).last?.repoRating)
        #expect(updated.started == ["tests": one[0], "strict": two[0], "env": two[1]])
        #expect(try setup.harness.database.repoRating(id: card.ratingId)?.startedChats == updated.started)

        await #expect(throws: RepoRatingError.unknownFixes(["nope"])) { try await owner.startFixChats(ratingId: card.ratingId, fixIds: ["nope"]) }
        await #expect(throws: RepoRatingError.notFound) { try await owner.startFixChats(ratingId: 999, fixIds: ["tests"]) }
    }

    @Test func anInvalidRatingGoesBackToThePilotWithoutACard() async throws {
        let (setup, owner) = try await makeChat()
        defer { setup.harness.cleanUp() }
        let chat = try await owner.createRequest("CHAT hi", in: setup.project)
        let agent = try #require(try setup.harness.database.chatOwner(taskId: chat.id!))
        #expect(setup.driver.tools(for: agent).contains(.postRepoRating))
        var draft = try RepoRatingDraftTests().draft()
        draft.fixes[0].prompt = ""

        do {
            _ = try await setup.driver.receive(.repoRating(draft), from: agent.id!)
            Issue.record("an invalid rating was accepted")
        } catch {
            #expect(error.localizedDescription.contains("The rating has problems, so the user didn’t see it."))
            #expect(error.localizedDescription.contains("- fix “env”: needs a prompt a fresh Commander chat can act on alone"))
        }
        #expect(cards(setup, chat).isEmpty)
        #expect(try ratings(setup).isEmpty)
    }

    func proposeSetup(_ setup: Setup, _ owner: ChatSession) async throws -> (Chat, Agent, ChatMessage) {
        let onboarding = try await owner.openOnboarding(in: setup.project, scan: ProjectScanner.scanFiles(repository: setup.project.filesRoot))
        let agent = try #require(try setup.harness.database.chatOwner(taskId: onboarding.id!))
        let session = try #require(setup.harness.runtime.session(for: agent))
        try await waitUntil { !session.isRunning }

        guard case .setupProposal(let proposal) = try HandoffTool.proposeSetup.decode(SetupProposalTests.arguments) else { throw HandoffError.missing("setup") }
        _ = try await setup.driver.receive(.setupProposal(proposal), from: agent.id!)
        let card = try #require(try setup.harness.database.chatMessages(taskId: onboarding.id!).last { $0.kind == .setupProposal })
        return (onboarding, agent, card)
    }

    func isEffectivelyEmpty(_ setup: Setup) -> Bool {
        ProjectScanner.scanFiles(repository: setup.project.filesRoot).isEffectivelyEmpty
    }

    @Test func onboardingEndsWithARatingCardAfterTheSetupIsApplied() async throws {
        let (setup, owner) = try await makeChat()
        defer { setup.harness.cleanUp() }
        try "print('todo')\n".write(to: setup.project.filesRoot.appending(path: "main.py"), atomically: true, encoding: .utf8)
        #expect(!isEffectivelyEmpty(setup))
        let (onboarding, agent, card) = try await proposeSetup(setup, owner)
        #expect(setup.driver.tools(for: agent).isSuperset(of: [.proposeSetup, .postRepoRating]))
        #expect(OnboardingDefinition.bundled.instructions.contains("Rate the repo."))
        #expect(OnboardingDefinition.bundled.instructions.contains("exactly one builder profile, with the id `developer`"))

        let files = try owner.applySetup(card, in: setup.project)

        #expect(setup.driver.ratingStarts[onboarding.id!] != nil)
        #expect(files.map(\.path).contains("api/AGENTS.md"))
        #expect(ProjectConfigLoader.load(repository: setup.project.filesRoot).agents.filter { $0.kind == .builder }.map(\.id) == ["developer"])
        try await waitUntil(timeout: .seconds(20)) { !cards(setup, onboarding).isEmpty }
        #expect(cards(setup, onboarding).first?.repoRating?.score == 72)
        let transcript = try String(contentsOf: setup.harness.runtime.paths.transcript(agent.id!), encoding: .utf8)
        #expect(transcript.contains("saturn:rate-repo"))
    }

    @Test func onboardingAnEmptyRepoFinishesWithoutARating() async throws {
        let (setup, owner) = try await makeChat()
        defer { setup.harness.cleanUp() }
        try FileManager.default.removeItem(at: setup.project.filesRoot.appending(path: "README.md"))
        let (onboarding, agent, card) = try await proposeSetup(setup, owner)
        #expect(isEffectivelyEmpty(setup))

        try owner.applySetup(card, in: setup.project)

        #expect(!isEffectivelyEmpty(setup))
        #expect(setup.driver.ratingStarts[onboarding.id!] == nil)
        let session = try #require(setup.harness.runtime.session(for: agent))
        let url = setup.harness.runtime.paths.transcript(agent.id!)
        func transcript() -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }
        try await waitUntil(timeout: .seconds(20)) { transcript().contains("onboarding is finished") && !session.isRunning }
        #expect(transcript().contains("the user applied your setup"))
        #expect(!transcript().contains("saturn:rate-repo"))
        #expect(!transcript().contains("post_repo_rating"))
        #expect(cards(setup, onboarding).isEmpty)
    }
}

@Suite struct SaturnSkillsTests {
    @Test func aLeadingRateRepoIsQualifiedWithThePluginName() {
        #expect(SaturnSkills.qualifyingCommand("/rate-repo") == "/saturn:rate-repo")
        #expect(SaturnSkills.qualifyingCommand("  /rate-repo  focus on tests") == "/saturn:rate-repo  focus on tests")
        #expect(SaturnSkills.qualifyingCommand("/saturn:rate-repo") == "/saturn:rate-repo")
        #expect(SaturnSkills.qualifyingCommand("/rate-repository") == "/rate-repository")
        #expect(SaturnSkills.qualifyingCommand("please /rate-repo") == "please /rate-repo")
        #expect(SaturnSkills.isRateRepo("/rate-repo\n") && SaturnSkills.isRateRepo("/saturn:rate-repo now"))
        #expect(!SaturnSkills.isRateRepo("/rate-repos"))
    }

    @Test func everyBundledSkillCommandIsQualified() {
        #expect(SaturnSkills.bundledCommands == ["rate-repo", "setup-tailscale"])
        #expect(SaturnSkills.qualifyingCommand("/setup-tailscale") == "/saturn:setup-tailscale")
        #expect(SaturnSkills.qualifyingCommand(" /setup-tailscale on the build box\n") == "/saturn:setup-tailscale on the build box")
        #expect(SaturnSkills.qualifyingCommand("/saturn:setup-tailscale") == "/saturn:setup-tailscale")
        #expect(SaturnSkills.qualifyingCommand("/setup-tailscalex") == "/setup-tailscalex")
        #expect(SaturnSkills.qualifyingCommand("set up /setup-tailscale") == "set up /setup-tailscale")
        #expect(SaturnSkills.qualifyingCommand("/rate-repo tests") == "/saturn:rate-repo tests")
        #expect(SaturnSkills.qualifyingCommand("/status") == "/status")
        #expect(!SaturnSkills.isRateRepo("/setup-tailscale"))
    }

    @MainActor @Test func chatGuidesPointSetupTailscaleAtTheBundledSkill() {
        let line = "When the user types `/setup-tailscale`, follow the bundled `saturn:setup-tailscale` skill"
        #expect(AgentRuntime.chatGuide([]).contains(line))
        #expect(AgentKind.commanderPrompt.contains(line))
    }

    @Test func thePluginIsWrittenToSaturnsDataFolderFromTheBundledSkills() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "saturn-skills-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(root: root)

        let plugin = try SaturnSkills.installPlugin(paths: paths)
        #expect(plugin == root.appending(path: "plugins/saturn", directoryHint: .isDirectory))
        let manifest = try String(contentsOf: plugin.appending(path: ".claude-plugin/plugin.json"), encoding: .utf8)
        #expect(manifest.contains(#""name":"saturn""#))
        let bundled = try #require(SaturnSkills.bundledSkills).appending(path: "rate-repo/SKILL.md")
        #expect(try Data(contentsOf: plugin.appending(path: "skills/rate-repo/SKILL.md")) == Data(contentsOf: bundled))
        #expect(SaturnSkills.launchArguments(paths: paths) == ["--plugin-dir", plugin.path])
        let tailscale = try #require(SaturnSkills.bundledSkills).appending(path: "setup-tailscale/SKILL.md")
        #expect(try Data(contentsOf: plugin.appending(path: "skills/setup-tailscale/SKILL.md")) == Data(contentsOf: tailscale))

        try "stale".write(to: plugin.appending(path: "skills/rate-repo/SKILL.md"), atomically: true, encoding: .utf8)
        try SaturnSkills.installPlugin(paths: paths)
        #expect(try Data(contentsOf: plugin.appending(path: "skills/rate-repo/SKILL.md")) == Data(contentsOf: bundled))
    }

    @Test func theSkillCarriesTheRubricAndTheFixPointRule() throws {
        let skill = try String(contentsOf: try #require(SaturnSkills.bundledSkills).appending(path: "rate-repo/SKILL.md"), encoding: .utf8)
        for category in RepoRubric.categories {
            #expect(skill.contains("### \(category.id) · \(category.name) · \(category.max)"))
        }
        #expect(skill.contains("A fix's points never exceed the points its category is missing"))
        #expect(skill.contains("`prompt`: the first message of a brand-new Commander chat"))
        #expect(skill.contains("Call `mcp__saturn__post_repo_rating`"))
    }
}

@MainActor
@Suite(.serialized) struct RepoRatingCommandTests {
    func withHarness(_ body: (DaemonHarness) async throws -> Void) async throws {
        let h = try await DaemonHarness.make()
        do {
            try await body(h)
        } catch {
            await h.cleanUp()
            throw error
        }
        await h.cleanUp()
    }

    func args<C: DaemonCommand>(_ command: C) throws -> [String: Any] {
        let envelope = try CommandCoding.envelope(command)
        return try #require(try JSONSerialization.jsonObject(with: envelope.args) as? [String: Any])
    }

    @Test func theCommandsUseTheWireNamesTheWebClientSends() throws {
        #expect(ChatCommands.RerateRepo.name == "chat.rerateRepo")
        #expect(ChatCommands.StartFixChats.name == "chat.startFixChats")
        #expect(ChatCommands.RepoRating.name == "chat.repoRating")
        #expect(try Set(args(ChatCommands.RerateRepo(chatID: 3)).keys) == ["chatID"])
        #expect(try Set(args(ChatCommands.StartFixChats(ratingID: 4, fixIDs: ["a"])).keys) == ["ratingID", "fixIDs"])
        #expect(try Set(args(ChatCommands.RepoRating(ratingID: 4)).keys) == ["ratingID"])
        for name in [ChatCommands.RerateRepo.name, ChatCommands.StartFixChats.name, ChatCommands.RepoRating.name] {
            #expect(RemoteAccessPolicy.allows(command: name))
        }

        let decoder = CommandCoding.decoder
        #expect(try decoder.decode(ChatCommands.RerateRepo.self, from: Data(#"{"taskId":7}"#.utf8)).chatID == 7)
        let start = try decoder.decode(ChatCommands.StartFixChats.self, from: Data(#"{"ratingId":2,"fixIds":["x","y"]}"#.utf8))
        #expect(start.ratingID == 2 && start.fixIDs == ["x", "y"])
        #expect(try decoder.decode(ChatCommands.RepoRating.self, from: Data(#"{"ratingId":9}"#.utf8)).ratingID == 9)
    }

    @Test func theDaemonRatesStartsFixChatsAndReturnsTheFullReport() async throws {
        try await withHarness { h in
            let project = try h.host.database.openProject(at: h.repo.root)
            let chat = try await h.host.perform(ChatCommands.Create(projectID: project.id!, text: "/rate-repo"))
            @MainActor func ratings() -> [ChatMessage] { ((try? h.host.database.chatMessages(taskId: chat.id!)) ?? []).filter { $0.kind == .repoRating } }
            try await waitUntil(timeout: .seconds(20)) { !ratings().isEmpty }
            let card = try #require(ratings().first?.repoRating)

            let detail = try await h.host.perform(ChatCommands.RepoRating(ratingID: card.ratingId))
            #expect(detail.report?.hasPrefix("# Agent readiness: 72/100") == true)
            #expect(detail.fixes.map(\.prompt) == [
                "FIX-TESTS Add a make test target that runs every suite.",
                "FIX-STRICT Turn on strict mode and fix the errors.",
                "FIX-ENV Document every environment variable in AGENTS.md.",
            ])
            #expect(detail.score == card.score && detail.previous == nil)
            let wire = try CommandCoding.encoder.encode(detail)
            let object = try #require(try JSONSerialization.jsonObject(with: wire) as? [String: Any])
            #expect(object["report"] is String && object["previous"] is NSNull && object["createdAt"] is String)

            let started = try await h.host.perform(ChatCommands.StartFixChats(ratingID: card.ratingId, fixIDs: ["tests", "strict"]))
            #expect(started.count == 2)
            #expect(try h.host.database.chatMessages(taskId: started[0]).first?.text == "FIX-TESTS Add a make test target that runs every suite.")
            #expect(ratings().first?.repoRating?.started == ["tests": started[0], "strict": started[1]])

            let session = try #require(h.host.chatSession.ownerSession(for: chat))
            try await waitUntil(timeout: .seconds(20)) { !session.isRunning }
            try await h.host.perform(ChatCommands.RerateRepo(chatID: chat.id!))
            try await waitUntil(timeout: .seconds(20)) { ratings().count == 2 }
            #expect(ratings().last?.repoRating?.previous?.score == 72)

            await #expect(throws: CommandFailure.self) { try await h.host.perform(ChatCommands.RepoRating(ratingID: 999)) }
        }
    }
}
