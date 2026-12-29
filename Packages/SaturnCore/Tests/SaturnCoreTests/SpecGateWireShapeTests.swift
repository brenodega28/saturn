import Foundation
import Testing
@testable import SaturnCore

@Suite struct SpecGateWireShapeTests {
    private func json<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    @Test func updateSpecWorkerArgsUseTheWebFieldNames() throws {
        let command = ChatCommands.UpdateSpecWorker(chatID: 7, draftID: "d1", taskKey: "t1", index: 2, role: "checker", model: "haiku")
        #expect(try json(command) == #"{"chatID":7,"draftID":"d1","index":2,"model":"haiku","role":"checker","taskKey":"t1"}"#)
        #expect(try json(ChatCommands.UpdateSpecWorker(chatID: 7, index: 0)) == #"{"chatID":7,"index":0}"#)
    }

    @Test func updateSpecWorkerReplyCarriesWorkersWithLeadPicks() throws {
        let worker = SpecWorker(role: "checker", name: "Checker", reason: "why", skills: ["qa"], model: "haiku", modelReason: "cheap", leadRole: "checker", leadModel: "sonnet")
        let info = SpecDraftInfo(version: 1, criteria: 2, review: SpecReviewStatus(), draftId: "d1", workers: [worker])
        let encoded = try json(info)
        #expect(encoded.contains(#""workers":[{"leadModel":"sonnet","leadRole":"checker","model":"haiku","model_reason":"cheap","name":"Checker","reason":"why","role":"checker","skills":["qa"]}]"#))
        #expect(encoded.contains(#""draftId":"d1""#))
    }

    @Test func stopTaskUsesChatIDAndAnIsoDate() throws {
        #expect(try json(ChatCommands.StopTask(chatID: 9)) == #"{"chatID":9}"#)
        let reply = ChatCommands.TaskStopped(stoppedAt: Date(timeIntervalSince1970: 1_700_000_000))
        #expect(try json(reply) == #"{"stoppedAt":"2023-11-14T22:13:20Z"}"#)
    }

    @Test func resolveGatesAndFindingsUseTheWebFieldNames() throws {
        #expect(try json(RunCommands.ResolveGates(runID: 3, proceed: true, requestID: 12)) == #"{"proceed":true,"requestID":12,"runID":3}"#)
        let finding = GateFinding(
            kind: .size, severity: .blocking, title: "Large change", detail: "d", agentName: "Dev 1", value: 665, limit: 400,
            files: [GateFindingFile(path: "b.swift", note: "+500")]
        )
        let encoded = try json(finding)
        #expect(encoded.contains(#""kind":"size""#) && encoded.contains(#""severity":"blocking""#))
        #expect(encoded.contains(#""value":665"#) && encoded.contains(#""limit":400"#))
        #expect(encoded.contains(#""files":[{"note":"+500","path":"b.swift"}]"#))
    }
}
