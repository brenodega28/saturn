import Foundation

extension SaturnHost {
    func registerCodeCommands() {
        router.register(CodeCommands.ReadFile.self) { command in
            let url = URL(fileURLWithPath: command.path)
            guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? handle.close() }
            return try handle.read(upToCount: command.maximumBytes) ?? Data()
        }
        router.register(CodeCommands.WriteFile.self) { command in
            let url = URL(fileURLWithPath: command.path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try command.data.write(to: url, options: .atomic)
            return Done()
        }
        router.register(CodeCommands.ListFiles.self) { [unowned self] command in
            let project = try requireProject(command.projectID)
            let output = try await requireGit(for: project).run(["ls-files", "--cached", "--others", "--exclude-standard"], in: project.url)
            return output.split(separator: "\n").map(String.init)
        }
        router.register(CodeCommands.UpdatePin.self) { [unowned self] command in
            guard try database.updatePin(id: command.pinID, status: command.status, response: command.response) != nil else { throw CommandFailure.notFound("The pin") }
            return Done()
        }
        router.register(CodeCommands.CreateComment.self) { [unowned self] command in
            try database.createComment(
                runId: command.runID, branchAgentId: command.branchAgentID, file: command.file, side: command.side,
                startLine: command.startLine, endLine: command.endLine, text: command.text
            )
            return Done()
        }
        router.register(CodeCommands.UpdateComment.self) { [unowned self] command in
            guard try database.updateComment(id: command.pinID, text: command.text) != nil else { throw CommandFailure.notFound("The comment") }
            return Done()
        }
        router.register(CodeCommands.DeletePin.self) { [unowned self] command in
            _ = try database.deletePin(id: command.pinID)
            return Done()
        }
        router.register(CodeCommands.ApproveOpenPins.self) { [unowned self] command in
            try database.approveOpenPins(runId: command.runID)
        }
        router.register(CodeCommands.SetViewed.self) { [unowned self] command in
            try database.setViewed(command.viewed, runId: command.runID, path: command.path, fingerprint: command.fingerprint)
            return Done()
        }
        router.register(CodeCommands.EncodeCorrection.self) { [unowned self] command in
            guard let correction = try await database.writer.read({ db in try Correction.fetchOne(db, id: command.correctionID) }) else {
                throw CommandFailure.notFound("The correction")
            }
            let project = try requireProject(correction.projectId)
            try await database.encode(correction, as: command.encoding, repository: project.url, git: try requireGit(for: project), files: project.filesRoot)
            return Done()
        }
        router.register(CodeCommands.Exec.self) { [unowned self] command in
            let project = try requireProject(command.projectID)
            let directory = command.directory.map { URL(fileURLWithPath: $0, isDirectory: true) }
            return ExecResult(try await requireGit(for: project).execute(command.arguments, in: directory))
        }
        router.register(CodeCommands.FileExists.self) { command in
            FileManager.default.fileExists(atPath: command.path)
        }
        router.register(CodeCommands.CreateDirectory.self) { command in
            try FileManager.default.createDirectory(atPath: command.path, withIntermediateDirectories: true)
            return Done()
        }
        router.register(CodeCommands.Subdirectories.self) { command in
            try await LocalFileSystem().subdirectories(of: URL(fileURLWithPath: command.path, isDirectory: true)).map(\.path)
        }
        router.register(CodeCommands.RemoveItem.self) { command in
            guard FileManager.default.fileExists(atPath: command.path) else { return Done() }
            try FileManager.default.removeItem(atPath: command.path)
            return Done()
        }
        router.register(CodeCommands.Git.self) { [unowned self] command in
            let project = try requireProject(command.projectID)
            let directory = command.directory.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? project.url
            return try await requireGit(for: project).run(command.arguments, in: directory)
        }
    }

    func registerRemoteAccessCommands() {
        router.register(RemoteAccessCommands.Status.self) { [unowned self] _ in
            try remoteAccessStatus()
        }
        router.register(RemoteAccessCommands.SetEnabled.self) { [unowned self] command in
            let remote = try requireRemoteAccess()
            let current = settings.remoteAccess ?? RemoteAccessSettings()
            let port = command.port ?? current.port
            guard port == 0 || (1024...65535).contains(port) else { throw CommandFailure(code: .invalidArguments, message: "Use a port from 1024 to 65535.") }
            if command.enabled {
                try await remote.start(port: port)
            } else {
                await remote.stop()
            }
            let saved = RemoteAccessSettings(enabled: command.enabled, port: remote.port ?? port)
            try updateSettings { $0.remoteAccess = saved }
            return try remoteAccessStatus()
        }
        router.register(RemoteAccessCommands.BeginPairing.self) { [unowned self] _ in
            let remote = try requireRemoteAccess()
            guard remote.isListening else { throw CommandFailure(code: .failed, message: "Turn on Remote access before pairing a device.") }
            return remote.beginPairing()
        }
        router.register(RemoteAccessCommands.Revoke.self) { [unowned self] command in
            let remote = try requireRemoteAccess()
            guard try remote.revoke(command.deviceID) else { throw CommandFailure.notFound("The device") }
            server?.closeSessions(of: command.deviceID)
            return Done()
        }
    }

    private func requireRemoteAccess() throws -> RemoteAccessServer {
        guard let remote = server?.remoteAccess else {
            throw CommandFailure(code: .failed, message: "Remote access needs the daemon to be listening for clients.")
        }
        return remote
    }

    private func remoteAccessStatus() throws -> RemoteAccessStatus {
        let remote = try requireRemoteAccess()
        let saved = settings.remoteAccess ?? RemoteAccessSettings()
        return RemoteAccessStatus(
            enabled: remote.isListening, port: remote.port ?? saved.port,
            addresses: remote.addresses, pairedDevices: remote.devices
        )
    }
}
