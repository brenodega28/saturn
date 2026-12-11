import Foundation

public enum MachineCommands {
    public struct Detail: DaemonCommand {
        public static let name = "machine.detail"
        public typealias Response = MachineDetail
        public init() {}
    }

    public struct RunDiagnostics: DaemonCommand {
        public static let name = "machine.runDiagnostics"
        public typealias Response = DiagnosticsReport
        public init() {}
    }

    public struct Fix: DaemonCommand {
        public static let name = "machine.fix"
        public typealias Response = MachineFixResult
        public var fixID: MachineFixID
        public init(fixID: MachineFixID) { self.fixID = fixID }
    }

    public struct Report: DaemonCommand {
        public static let name = "machine.report"
        public typealias Response = MachineReportText
        public init() {}
    }
}
