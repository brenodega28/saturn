@testable import SaturnCore

extension RemoteTaskReports {
    static func commanderPrompt(_ ref: RemoteTaskRef, state: TaskReportState) -> String {
        ref.crossDaemonTask.commanderPrompt(state)
    }
}

extension GuestCommander {
    static func commanderPrompt(_ task: MachineTask, machine name: String, state: TaskReportState) -> String {
        crossDaemonTask(task, machine: name).commanderPrompt(state)
    }
}
