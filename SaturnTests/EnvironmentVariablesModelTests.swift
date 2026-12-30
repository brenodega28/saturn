import SaturnCore
import Testing

@testable import Saturn

@MainActor
struct EnvironmentVariablesModelTests {
    @Test func mergesMetadataWithValuesAndSorts() {
        let rows = EnvVariableRow.merge(
            [EnvVariable(name: "B", hasValue: true, reason: "why"), EnvVariable(name: "A", hasValue: false, requested: true, requestedBy: "Pilot")],
            values: ["B": "secret", "C": "orphan"]
        )
        #expect(rows.map(\.name) == ["A", "B", "C"])
        #expect(rows[0].isRequestedEmpty)
        #expect(rows[0].requestedLabel == "Requested by Pilot")
        #expect(rows[1].value == "secret" && rows[1].reason == "why")
        #expect(rows[2].hasValue)
    }

    @Test func requestedWithoutAgentNameSaysAnAgent() {
        let row = EnvVariableRow.merge([EnvVariable(name: "A", hasValue: false, requested: true)], values: [:])[0]
        #expect(row.requestedLabel == "Requested by an agent")
    }

    @Test func saveWritesStoreThenTouchesAndRefreshes() async throws {
        let store = InMemoryProjectEnvironmentStore()
        var touched: [String] = []
        let model = EnvironmentVariablesModel(
            projectId: 1, store: store, list: { [EnvVariable(name: "TOKEN", hasValue: true)] }, touch: { touched.append($0) }
        )
        #expect(await model.save(name: "TOKEN", value: "x"))
        #expect(try store.variables(projectId: 1) == ["TOKEN": "x"])
        #expect(touched == ["TOKEN"])
        #expect(model.rows.first?.value == "x")
        #expect(await model.remove(name: "TOKEN"))
        #expect(try store.variables(projectId: 1).isEmpty)
        #expect(touched == ["TOKEN", "TOKEN"])
    }

    @Test func invalidNameIsRejectedWithoutTouching() async {
        var touched = false
        let model = EnvironmentVariablesModel(projectId: 1, store: InMemoryProjectEnvironmentStore(), list: { [] }, touch: { _ in touched = true })
        #expect(await model.save(name: "bad name", value: "x") == false)
        #expect(model.error != nil)
        #expect(!touched)
    }
}
