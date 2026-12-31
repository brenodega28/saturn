@testable import SaturnCore

extension RemoteTaskReports {
    static func commanderPrompt(_ ref: RemoteTaskRef, state: TaskReportState) -> String {
        ref.crossDaemonTask.commanderPrompt(state)
    }
}
