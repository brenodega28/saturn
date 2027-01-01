import Foundation
import GRDB
import Testing
@testable import SaturnCore

struct DecodedSample: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let json: String
    let required: [String]
    let optional: [String]
    let emptied: [String: String]
    let decodeOrder: [String]
    let recode: @Sendable (String) throws -> String

    init<Value: Codable>(
        _ type: Value.Type, json: String, required: [String] = [], optional: [String] = [], emptied: [String: String], decodeOrder: [String]
    ) {
        testDescription = String(reflecting: type)
        self.json = json
        self.required = required
        self.optional = optional
        self.emptied = emptied
        self.decodeOrder = decodeOrder
        recode = { text in
            let value = try ProtocolMessage.decoder.decode(Value.self, from: Data(text.utf8))
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return String(decoding: try encoder.encode(value), as: UTF8.self)
        }
    }

    func json(replacing changes: [String: String] = [:], without missing: [String] = []) throws -> String {
        var fields = try fields()
        for (key, text) in changes { fields[key] = try Self.parse(text) }
        return try Self.compact(fields.filter { !missing.contains($0.key) })
    }

    func json(keepingOnly keys: [String]) throws -> String {
        try Self.compact(try fields().filter { keys.contains($0.key) })
    }

    func wrongValue(for key: String) throws -> String {
        try fields()[key] is String ? "{}" : "\"wrong\""
    }

    func arrayKeys() throws -> [String] {
        try fields().filter { $0.value is [Any] }.map(\.key)
    }

    func fields() throws -> [String: Any] {
        try #require(try Self.parse(json) as? [String: Any])
    }

    private static func parse(_ text: String) throws -> Any {
        try JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed)
    }

    private static func compact(_ fields: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .withoutEscapingSlashes]), as: UTF8.self)
    }
}

extension DecodedSample {
    static let all: [DecodedSample] = [
        DecodedSample(
            ChatCommands.Close.self, json: #"{"chatID":4,"reason":"dropped","withDependents":true}"#,
            required: ["chatID", "reason"], emptied: ["withDependents": "false"], decodeOrder: ["chatID", "reason", "withDependents"]
        ),
        DecodedSample(
            ChatCommands.Delete.self, json: #"{"chatID":4,"withDependents":true}"#,
            required: ["chatID"], emptied: ["withDependents": "false"], decodeOrder: ["chatID", "withDependents"]
        ),
        DecodedSample(
            ExplorerPage.Use.self, json: #"{"how":"reads it","itemId":"api/users"}"#,
            required: ["itemId"], emptied: ["how": #""""#], decodeOrder: ["itemId", "how"]
        ),
        DecodedSample(
            ExplorerPage.StoredIn.self, json: #"{"detail":"one row each","name":"users"}"#,
            required: ["name"], emptied: ["detail": #""""#], decodeOrder: ["name", "detail"]
        ),
        DecodedSample(
            ExplorerPage.self,
            json: #"{"about":"Users","sections":[{"id":"s","kind":"text","text":"Hi","title":"T"}],"stats":[{"k":"Rows","v":"9"}],"storedIn":{"detail":"d","name":"n"},"usedBy":[{"how":"h","itemId":"i"}]}"#,
            optional: ["storedIn"], emptied: ["about": #""""#, "stats": "[]", "sections": "[]", "usedBy": "[]"],
            decodeOrder: ["about", "stats", "sections", "usedBy", "storedIn"]
        ),
        DecodedSample(
            PlanSpec.self, json: #"{"acceptance_criteria":["c"],"interfaces":["i"],"out_of_scope":["o"],"verification":"v"}"#,
            emptied: ["interfaces": "[]", "out_of_scope": "[]", "acceptance_criteria": "[]", "verification": #""""#],
            decodeOrder: ["interfaces", "out_of_scope", "acceptance_criteria", "verification"]
        ),
        DecodedSample(
            EvidenceDraft.self, json: #"{"file":"a.png","kind":"screenshot","note":"n","title":"t"}"#,
            required: ["kind", "file", "title"], emptied: ["note": #""""#], decodeOrder: ["kind", "file", "title", "note"]
        ),
        DecodedSample(
            HumanQuestion.self, json: #"{"options":["a","b"],"question":"Which?"}"#,
            required: ["question"], emptied: ["options": "[]"], decodeOrder: ["question", "options"]
        ),
        DecodedSample(
            StepOutput.self,
            json: #"{"branchHeads":{"main":"abc"},"checks":[],"summary":"done","taskResults":[{"agentName":"dj","planTaskId":"1","summary":"s"}]}"#,
            optional: ["summary"], emptied: ["taskResults": "[]", "branchHeads": "{}", "checks": "[]"],
            decodeOrder: ["plan", "verdict", "summary", "taskResults", "branchHeads", "checks", "gates"]
        ),
        DecodedSample(
            AntigravityLimits.self,
            json: #"{"needsSignIn":true,"notInstalled":true,"quotas":[{"group":"g","remaining":0.5,"window":"weekly"}]}"#,
            emptied: ["quotas": "[]", "needsSignIn": "false", "notInstalled": "false"], decodeOrder: ["quotas", "needsSignIn", "notInstalled"]
        ),
        DecodedSample(
            PlanLimits.Claude.self,
            json: #"{"needsKeychainAccess":true,"needsSignIn":true,"session":{"utilization":1.5},"week":{"utilization":2.5}}"#,
            optional: ["session", "week"], emptied: ["needsSignIn": "false", "needsKeychainAccess": "false"],
            decodeOrder: ["session", "week", "needsSignIn", "needsKeychainAccess"]
        ),
        DecodedSample(
            SpendSummary.self, json: #"{"monthUSD":9.5,"weekUSD":1.25}"#,
            emptied: ["weekUSD": "0", "monthUSD": "0"], decodeOrder: ["weekUSD", "monthUSD"]
        ),
        DecodedSample(
            LiveAgent.self,
            json: #"{"backgroundJobs":[{"id":"b","kind":"shell","startedAt":"2027-01-15T08:00:00Z","title":"t"}],"canResume":true,"isQueued":true,"isRunning":true,"isSettingUp":true,"isStopping":true,"isUpdatingMemory":true,"lastOutputAt":"2027-01-15T08:00:00Z","queuedMessageIds":[3],"queuedMessages":["m"],"retryingAt":"2027-01-15T08:00:01Z","setupFailed":true}"#,
            optional: ["lastOutputAt", "retryingAt"],
            emptied: [
                "isRunning": "false", "isStopping": "false", "isQueued": "false", "canResume": "false", "isSettingUp": "false",
                "setupFailed": "false", "isUpdatingMemory": "false", "queuedMessages": "[]", "queuedMessageIds": "[]", "backgroundJobs": "[]",
            ],
            decodeOrder: [
                "isRunning", "isStopping", "isQueued", "canResume", "isSettingUp", "setupFailed", "isUpdatingMemory", "queuedMessages",
                "queuedMessageIds", "lastOutputAt", "retryingAt", "apiRetry", "backgroundJobs",
            ]
        ),
    ]
}

private enum DecodingFailure: Equatable {
    case wrongType([String]), missingKey([String]), missingValue([String]), other

    init(_ error: any Error) {
        func path(_ context: DecodingError.Context) -> [String] { context.codingPath.map(\.stringValue) }
        switch error as? DecodingError {
        case .typeMismatch(_, let context): self = .wrongType(path(context))
        case .keyNotFound(let key, let context): self = .missingKey(path(context) + [key.stringValue])
        case .valueNotFound(_, let context): self = .missingValue(path(context))
        default: self = .other
        }
    }
}

@Suite struct MissingFieldDecodingTests {
    private func failure(_ sample: DecodedSample, _ json: String) -> DecodingFailure? {
        do {
            _ = try sample.recode(json)
            return nil
        } catch {
            return DecodingFailure(error)
        }
    }

    @Test(arguments: DecodedSample.all) func aCompleteValueKeepsItsExactJSON(_ sample: DecodedSample) throws {
        #expect(try sample.recode(sample.json) == sample.json)
    }

    @Test(arguments: DecodedSample.all) func aMissingOrNullFieldIsReadAsEmptyAndWrittenOut(_ sample: DecodedSample) throws {
        for (key, empty) in sample.emptied {
            let expected = try sample.json(replacing: [key: empty])
            #expect(try sample.recode(try sample.json(without: [key])) == expected, "\(key) missing")
            #expect(try sample.recode(try sample.json(replacing: [key: "null"])) == expected, "\(key) null")
            #expect(try sample.recode(expected) == expected, "\(key) empty")
        }
    }

    @Test(arguments: DecodedSample.all) func onlyTheRequiredFieldsAreNeeded(_ sample: DecodedSample) throws {
        let expected = try sample.json(replacing: sample.emptied, without: sample.optional)
        #expect(try sample.recode(try sample.json(keepingOnly: sample.required)) == expected)
    }

    @Test(arguments: DecodedSample.all) func aMissingOrNullOptionalFieldIsLeftOut(_ sample: DecodedSample) throws {
        for key in sample.optional {
            let expected = try sample.json(without: [key])
            #expect(try sample.recode(expected) == expected, "\(key) missing")
            #expect(try sample.recode(try sample.json(replacing: [key: "null"])) == expected, "\(key) null")
        }
    }

    @Test(arguments: DecodedSample.all) func aRequiredFieldMustBePresent(_ sample: DecodedSample) throws {
        for key in sample.required {
            #expect(failure(sample, try sample.json(without: [key])) == .missingKey([key]))
            #expect(failure(sample, try sample.json(replacing: [key: "null"])) == .missingValue([key]))
        }
    }

    @Test(arguments: DecodedSample.all) func aWrongTypeFailsAtItsField(_ sample: DecodedSample) throws {
        for key in try sample.fields().keys {
            #expect(failure(sample, try sample.json(replacing: [key: try sample.wrongValue(for: key)])) == .wrongType([key]))
        }
        for key in try sample.arrayKeys() {
            #expect(failure(sample, try sample.json(replacing: [key: "[true]"])) == .wrongType([key, "Index 0"]))
        }
    }

    @Test(arguments: DecodedSample.all) func theFirstOfTwoWrongFieldsIsReported(_ sample: DecodedSample) throws {
        for (index, first) in sample.decodeOrder.enumerated() {
            for second in sample.decodeOrder.dropFirst(index + 1) {
                let json = try sample.json(replacing: [first: try sample.wrongValue(for: first), second: try sample.wrongValue(for: second)])
                #expect(failure(sample, json) == .wrongType([first]), "\(first) and \(second)")
            }
        }
    }

    @Test(arguments: DecodedSample.all) func unknownFieldsAreIgnored(_ sample: DecodedSample) throws {
        #expect(try sample.recode(try sample.json(replacing: ["addedLater": #"{"a":[1]}"#])) == sample.json)
    }

    @Test(arguments: DecodedSample.all) func everyFieldIsInTheDecodeOrder(_ sample: DecodedSample) throws {
        #expect(Set(try sample.fields().keys).isSubset(of: sample.decodeOrder))
        #expect(Set(sample.required + sample.optional + sample.emptied.keys) == Set(try sample.fields().keys))
    }

    @Test func initializersStartEmpty() {
        #expect(!ChatCommands.Close(chatID: 1, reason: .dropped).withDependents)
        #expect(!ChatCommands.Delete(chatID: 1).withDependents)
        #expect(ExplorerPage() == ExplorerPage(about: "", stats: [], sections: [], usedBy: [], storedIn: nil))
        #expect(PlanSpec().isEmpty)
        #expect(EvidenceDraft(kind: .screenshot, file: "a", title: "t").note.isEmpty)
        #expect(HumanQuestion(question: "q").options.isEmpty)
        #expect(StepOutput() == StepOutput(plan: nil, verdict: nil, summary: nil, taskResults: [], branchHeads: [:], checks: [], gates: nil))
        #expect(AntigravityLimits() == AntigravityLimits(quotas: [], needsSignIn: false, notInstalled: false))
        #expect(PlanLimits.Claude() == PlanLimits.Claude(session: nil, week: nil, needsSignIn: false, needsKeychainAccess: false))
        #expect(SpendSummary() == SpendSummary(weekUSD: 0, monthUSD: 0))
        let agent = LiveAgent()
        #expect([agent.isRunning, agent.isStopping, agent.isQueued, agent.canResume, agent.isSettingUp, agent.setupFailed, agent.isUpdatingMemory] == Array(repeating: false, count: 7))
        #expect(agent.queuedMessages.isEmpty && agent.queuedMessageIds.isEmpty && agent.backgroundJobs.isEmpty)
    }

    @Test func equalityAndHashingFollowEachField() {
        func differ<Value: Hashable>(_ left: Value, _ right: Value) -> Bool { left != right && Set([left, right, left]).count == 2 }
        #expect(differ(SpendSummary(weekUSD: 1), SpendSummary(monthUSD: 1)))
        #expect(differ(AntigravityLimits(needsSignIn: true), AntigravityLimits(notInstalled: true)))
        #expect(differ(PlanLimits.Claude(needsSignIn: true), PlanLimits.Claude(needsKeychainAccess: true)))
        #expect(differ(PlanSpec(interfaces: ["a"]), PlanSpec(outOfScope: ["a"])))
        #expect(differ(HumanQuestion(question: "q", options: ["a"]), HumanQuestion(question: "q")))
        #expect(differ(EvidenceDraft(kind: .screenshot, file: "a", title: "t", note: "n"), EvidenceDraft(kind: .screenshot, file: "a", title: "t")))
        #expect(differ(StepOutput(branchHeads: ["a": "b"]), StepOutput()))
        #expect(differ(ExplorerPage(about: "a"), ExplorerPage()))
        #expect(differ(ExplorerPage.Use(itemId: "i", how: "a"), ExplorerPage.Use(itemId: "i", how: "")))
        #expect(differ(ExplorerPage.StoredIn(name: "n", detail: "a"), ExplorerPage.StoredIn(name: "n", detail: "")))
        var running = LiveAgent()
        running.isRunning = true
        var queued = LiveAgent()
        queued.isQueued = true
        #expect(differ(running, queued))
    }

    @Test func aPartlyEmptyPlanKeepsItsSpecAndAnEmptyOneDropsIt() throws {
        func spec(_ json: String) throws -> PlanSpec? {
            try JSONDecoder().decode(Plan.self, from: Data(#"{"summary":"s","tasks":[],"spec":\#(json)}"#.utf8)).spec
        }
        #expect(try spec(#"{"verification":"run it"}"#) == PlanSpec(verification: "run it"))
        #expect(try spec(#"{"interfaces":null}"#) == nil)
        #expect(try spec("{}") == nil)
    }

    @Test func agentToolArgumentsMayLeaveFieldsOut() throws {
        let evidence = try HandoffTool.attachEvidence.decode(.object(["kind": .string("screenshot"), "file": .string("a.png"), "title": .string("t")]))
        #expect(evidence == .evidence(EvidenceDraft(kind: .screenshot, file: "a.png", title: "t")))
        let question = try HandoffTool.askHuman.decode(.object([
            "question": .string("q"), "questions": .array([.object(["question": .string("one"), "options": .null]), .object(["question": .string("two")])]),
        ]))
        #expect(question == .question("q", [HumanQuestion(question: "one"), HumanQuestion(question: "two")]))
    }

    @Test func liveStateWritesEveryAgentFieldAndReadsAPartialOne() throws {
        var live = LiveState()
        live.agents = [5: LiveAgent()]
        live.spend = SpendSummary(weekUSD: 1)
        let json = String(decoding: try ProtocolMessage.encode(.live(live)), as: UTF8.self)
        for field in ["isRunning", "isStopping", "isQueued", "canResume", "isSettingUp", "setupFailed", "isUpdatingMemory"] {
            #expect(json.contains("\"\(field)\":false"))
        }
        for field in ["queuedMessages", "queuedMessageIds", "backgroundJobs"] { #expect(json.contains("\"\(field)\":[]")) }
        #expect(json.contains(#""monthUSD":0"#))
        let partial = try ProtocolMessage.decode(Data(#"{"live":{"_0":{"agents":[5,{"isRunning":true}],"spend":{"weekUSD":2}}}}"#.utf8))
        guard case .live(let decoded) = partial else {
            Issue.record("Expected a live message")
            return
        }
        #expect(decoded.agent(5).isRunning)
        #expect(decoded.agent(5).queuedMessages.isEmpty)
        #expect(decoded.spend == SpendSummary(weekUSD: 2))
    }

    @Test func rowsStoredWithoutTheFieldsAreStillRead() throws {
        let database = try AppDatabase.inMemory()
        let projectId = try #require(try database.openProject(at: FileManager.default.temporaryDirectory).id)
        let request = try database.createChatRequest(ChatRequest(
            projectId: projectId, kind: .question, title: "t", questions: [HumanQuestion(question: "q")], createdAt: .now
        ))
        let item = ExplorerItem(
            projectId: projectId, id: "i", part: "api", level: .item, kind: "k", kindLabel: "K", tone: .build, name: "n",
            page: ExplorerPage(usedBy: [.init(itemId: "a", how: "")]), updatedAt: .now
        )
        try database.writer.write { db in
            try item.insert(db)
            #expect(try String.fetchOne(db, sql: "SELECT questions FROM chatRequest") == #"[{"options":[],"question":"q"}]"#)
            #expect(try String.fetchOne(db, sql: "SELECT page FROM explorerItem") == #"{"about":"","sections":[],"stats":[],"usedBy":[{"how":"","itemId":"a"}]}"#)
            try db.execute(sql: #"UPDATE chatRequest SET questions = '[{"question":"q"}]'"#)
            try db.execute(sql: #"UPDATE explorerItem SET page = '{"usedBy":[{"itemId":"a"}],"storedIn":{"name":"users"}}'"#)
        }
        let (stored, page) = try database.writer.read { db in
            (try ChatRequest.fetchOne(db, key: request.id), try ExplorerItem.fetchOne(db)?.page)
        }
        #expect(stored?.questions == [HumanQuestion(question: "q")])
        #expect(page == ExplorerPage(usedBy: [.init(itemId: "a", how: "")], storedIn: .init(name: "users", detail: "")))
        #expect(RunTimeline.decodeOutput(#"{"summary":"done"}"#) == StepOutput(summary: "done"))
        let planned = RunTimeline.decodeOutput(#"{"plan":{"summary":"s","tasks":[],"spec":{"verification":"v"}},"taskResults":[]}"#)
        #expect(planned.plan?.spec == PlanSpec(verification: "v"))
        #expect(planned.branchHeads.isEmpty && planned.checks.isEmpty)
    }
}
