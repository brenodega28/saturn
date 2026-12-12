import Foundation

public enum CodeCommands {
    public struct ReadFile: DaemonCommand {
        public static let name = "code.readFile"
        public typealias Response = Data?
        public var path: String
        public var maximumBytes: Int
        public init(path: String, maximumBytes: Int = 4 * 1024 * 1024) {
            self.path = path
            self.maximumBytes = maximumBytes
        }
    }

    public struct WriteFile: DaemonCommand {
        public static let name = "code.writeFile"
        public var path: String
        public var data: Data
        public init(path: String, data: Data) {
            self.path = path
            self.data = data
        }
    }

    public struct ListFiles: DaemonCommand {
        public static let name = "code.listFiles"
        public typealias Response = [String]
        public var projectID: Int64
        public init(projectID: Int64) { self.projectID = projectID }
    }

    public struct Git: DaemonCommand {
        public static let name = "code.git"
        public typealias Response = String
        public var projectID: Int64
        public var arguments: [String]
        public var directory: String?
        public init(projectID: Int64, arguments: [String], directory: String? = nil) {
            self.projectID = projectID
            self.arguments = arguments
            self.directory = directory
        }
    }

    public struct Exec: DaemonCommand {
        public static let name = "code.exec"
        public typealias Response = ExecResult
        public var projectID: Int64
        public var arguments: [String]
        public var directory: String?
        public init(projectID: Int64, arguments: [String], directory: String?) {
            self.projectID = projectID
            self.arguments = arguments
            self.directory = directory
        }
    }

    public struct FileExists: DaemonCommand {
        public static let name = "code.fileExists"
        public typealias Response = Bool
        public var path: String
        public init(path: String) { self.path = path }
    }

    public struct CreateDirectory: DaemonCommand {
        public static let name = "code.createDirectory"
        public var path: String
        public init(path: String) { self.path = path }
    }

    public struct Subdirectories: DaemonCommand {
        public static let name = "code.subdirectories"
        public typealias Response = [String]
        public var path: String
        public init(path: String) { self.path = path }
    }

    public struct RemoveItem: DaemonCommand {
        public static let name = "code.removeItem"
        public var path: String
        public init(path: String) { self.path = path }
    }

    public struct UpdatePin: DaemonCommand {
        public static let name = "code.updatePin"
        public var pinID: Int64
        public var status: PinStatus
        public var response: String?
        public init(pinID: Int64, status: PinStatus, response: String?) {
            self.pinID = pinID
            self.status = status
            self.response = response
        }
    }

    public struct CreateComment: DaemonCommand {
        public static let name = "code.createComment"
        public var runID: Int64
        public var branchAgentID: Int64?
        public var file: String
        public var side: PinSide
        public var startLine: Int
        public var endLine: Int
        public var text: String
        public init(runID: Int64, branchAgentID: Int64?, file: String, side: PinSide, startLine: Int, endLine: Int, text: String) {
            self.runID = runID
            self.branchAgentID = branchAgentID
            self.file = file
            self.side = side
            self.startLine = startLine
            self.endLine = endLine
            self.text = text
        }
    }

    public struct UpdateComment: DaemonCommand {
        public static let name = "code.updateComment"
        public var pinID: Int64
        public var text: String
        public init(pinID: Int64, text: String) {
            self.pinID = pinID
            self.text = text
        }
    }

    public struct DeletePin: DaemonCommand {
        public static let name = "code.deletePin"
        public var pinID: Int64
        public init(pinID: Int64) { self.pinID = pinID }
    }

    public struct ApproveOpenPins: DaemonCommand {
        public static let name = "code.approveOpenPins"
        public typealias Response = Int
        public var runID: Int64
        public init(runID: Int64) { self.runID = runID }
    }

    public struct SetViewed: DaemonCommand {
        public static let name = "code.setViewed"
        public var runID: Int64
        public var path: String
        public var fingerprint: String
        public var viewed: Bool
        public init(runID: Int64, path: String, fingerprint: String, viewed: Bool) {
            self.runID = runID
            self.path = path
            self.fingerprint = fingerprint
            self.viewed = viewed
        }
    }

    public struct EncodeCorrection: DaemonCommand {
        public static let name = "code.encodeCorrection"
        public var correctionID: Int64
        public var encoding: CorrectionEncoding
        public init(correctionID: Int64, encoding: CorrectionEncoding) {
            self.correctionID = correctionID
            self.encoding = encoding
        }
    }
}
