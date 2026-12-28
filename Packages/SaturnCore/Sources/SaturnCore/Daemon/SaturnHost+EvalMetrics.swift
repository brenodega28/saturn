import Foundation

extension SaturnHost {
    var evalMachine: EvalMachine {
        EvalMachine(daemonID: identity.id.uuidString, name: identity.name)
    }

    func registerEvalMetricsCommands() {
        router.register(EvalCommands.Metrics.self) { [unowned self] command in
            guard command.since <= command.until else { throw CommandFailure(code: .invalidArguments, message: "The start date must come before the end date.") }
            return try database.evalMetrics(projectID: command.projectID, since: command.since, until: command.until, machine: evalMachine)
        }
    }
}
