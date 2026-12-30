import Observation
import SaturnCore

struct EnvVariableRow: Identifiable, Hashable {
    var name: String
    var value: String
    var hasValue: Bool
    var requested: Bool
    var requestedBy: String?
    var reason: String?

    var id: String { name }
    var isRequestedEmpty: Bool { requested && !hasValue }
    var requestedLabel: String { "Requested by \(requestedBy ?? "an agent")" }

    static func merge(_ variables: [EnvVariable], values: [String: String]) -> [EnvVariableRow] {
        var rows = variables.map { variable in
            EnvVariableRow(
                name: variable.name, value: values[variable.name] ?? "", hasValue: values[variable.name] != nil,
                requested: variable.requested, requestedBy: variable.requestedBy, reason: variable.reason
            )
        }
        let known = Set(variables.map(\.name))
        for (name, value) in values where !known.contains(name) {
            rows.append(EnvVariableRow(name: name, value: value, hasValue: true, requested: false))
        }
        return rows.sorted { $0.name < $1.name }
    }
}

@MainActor
@Observable
final class EnvironmentVariablesModel {
    typealias Lister = () async throws -> [EnvVariable]
    typealias Toucher = (String) async throws -> Void

    let projectId: Int64
    var rows: [EnvVariableRow] = []
    var error: String?

    @ObservationIgnored private let store: any ProjectEnvironmentStore
    @ObservationIgnored private let list: Lister
    @ObservationIgnored private let touch: Toucher

    init(projectId: Int64, store: any ProjectEnvironmentStore, list: @escaping Lister, touch: @escaping Toucher, rows: [EnvVariableRow] = []) {
        self.rows = rows
        self.projectId = projectId
        self.store = store
        self.list = list
        self.touch = touch
    }

    func refresh() async {
        do {
            let metadata = try await list()
            rows = EnvVariableRow.merge(metadata, values: try store.variables(projectId: projectId))
        } catch {
            self.error = error.localizedDescription
        }
    }

    @discardableResult
    func save(name: String, value: String) async -> Bool {
        await write(name: name) { try store.set(value, name: name, projectId: projectId) }
    }

    @discardableResult
    func remove(name: String) async -> Bool {
        await write(name: name) { try store.remove(name: name, projectId: projectId) }
    }

    func validationError(for name: String) -> String? {
        do {
            try ProjectEnvironmentName.validate(name)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private func write(name: String, _ change: () throws -> Void) async -> Bool {
        error = nil
        do {
            try ProjectEnvironmentName.validate(name)
            try change()
            try await touch(name)
        } catch {
            self.error = error.localizedDescription
            await refresh()
            return false
        }
        await refresh()
        return true
    }
}
