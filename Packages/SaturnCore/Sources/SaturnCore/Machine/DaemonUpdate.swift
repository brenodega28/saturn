import Foundation

public enum DaemonUpdate {
    public static func isAvailable(daemonVersion: String, bundled: DaemonBuild?) -> Bool? {
        guard let bundled else { return nil }
        return daemonVersion != SaturnProtocol.displayVersion(build: bundled)
    }

    public static func confirmationTitle(machine: String) -> String {
        "Update the Saturn daemon on \(machine)?"
    }

    public static func confirmationMessage(runningTasks: Int) -> String {
        switch runningTasks {
        case ...0: "No tasks are running."
        case 1: "1 running task will be stopped while the daemon updates."
        default: "\(runningTasks) running tasks will be stopped while the daemon updates."
        }
    }
}

extension MachineDetail {
    public func checkingUpdate(against bundled: DaemonBuild?) -> MachineDetail {
        var detail = self
        detail.daemonUpdateAvailable = DaemonUpdate.isAvailable(daemonVersion: daemonVersion, bundled: bundled) ?? daemonUpdateAvailable
        return detail
    }
}
