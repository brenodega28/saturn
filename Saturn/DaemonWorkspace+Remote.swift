import AppKit
import CryptoKit
import SaturnCore
import Foundation

struct RemoteProjectStatus: Equatable {
    var info: RemoteHostInfo?
    var error: String?
    var isConnecting = false
    var filesPulledAt: Date?
    var syncError: String?
}

struct RemoteConfigDiff: Sendable {
    var uploads: [(path: String, data: Data)]
    var removals: [String]
    var updatedManifest: [String: String]

    var isEmpty: Bool { uploads.isEmpty && removals.isEmpty }
}

/// Performs remote project config file stat/hash scans off `@MainActor`, short-circuiting via
/// `(mtime, fileSize)` fingerprints so idle ticks read zero files and burn zero `@MainActor` time.
actor RemoteConfigSyncScanner {
    private struct FileFingerprint: Equatable, Sendable {
        var mtime: Date?
        var size: Int64
    }

    private struct CachedProjectScan: Sendable {
        var manifestFingerprint: FileFingerprint
        var files: [String: FileFingerprint]
        var hashes: [String: String]
        var manifest: [String: String]
    }

    private var cache: [Int64: CachedProjectScan] = [:]

    func scan(projectID: Int64, cacheRoot: URL) -> RemoteConfigDiff? {
        let projectDir = cacheRoot.appending(path: "projects/\(projectID)", directoryHint: .isDirectory)
        let manifestURL = projectDir.appending(path: "manifest.json")
        let filesDir = projectDir.appending(path: "files", directoryHint: .isDirectory)

        guard let manifestFP = Self.fingerprint(of: manifestURL) else {
            cache[projectID] = nil
            return nil
        }

        let currentFingerprints = Self.collectFingerprints(in: filesDir)
        if let previous = cache[projectID],
           previous.manifestFingerprint == manifestFP,
           previous.files == currentFingerprints {
            return nil
        }

        let manifest: [String: String]
        if let previous = cache[projectID], previous.manifestFingerprint == manifestFP {
            manifest = previous.manifest
        } else {
            manifest = (try? Data(contentsOf: manifestURL)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        }

        let previousFiles = cache[projectID]?.files ?? [:]
        let previousHashes = cache[projectID]?.hashes ?? [:]

        var hashes: [String: String] = [:]
        hashes.reserveCapacity(currentFingerprints.count)
        var uploads: [(path: String, data: Data)] = []

        for (relativePath, fp) in currentFingerprints {
            if previousFiles[relativePath] == fp, let cachedHash = previousHashes[relativePath] {
                hashes[relativePath] = cachedHash
                if manifest[relativePath] != cachedHash,
                   let data = try? Data(contentsOf: filesDir.appending(path: relativePath)) {
                    uploads.append((relativePath, data))
                }
            } else if let data = try? Data(contentsOf: filesDir.appending(path: relativePath)) {
                let hash = Self.sha256Hex(of: data)
                hashes[relativePath] = hash
                if manifest[relativePath] != hash {
                    uploads.append((relativePath, data))
                }
            }
        }

        var removals: [String] = []
        for path in manifest.keys where currentFingerprints[path] == nil {
            removals.append(path)
        }

        if uploads.isEmpty && removals.isEmpty {
            cache[projectID] = CachedProjectScan(
                manifestFingerprint: manifestFP,
                files: currentFingerprints,
                hashes: hashes,
                manifest: manifest
            )
            return nil
        }

        return RemoteConfigDiff(uploads: uploads, removals: removals, updatedManifest: hashes)
    }

    func recordUploaded(projectID: Int64, cacheRoot: URL, manifest: [String: String]) throws {
        let projectDir = cacheRoot.appending(path: "projects/\(projectID)", directoryHint: .isDirectory)
        let manifestURL = projectDir.appending(path: "manifest.json")
        let filesDir = projectDir.appending(path: "files", directoryHint: .isDirectory)
        try JSONEncoder().encode(manifest).write(to: manifestURL, options: .atomic)
        if let manifestFP = Self.fingerprint(of: manifestURL) {
            cache[projectID] = CachedProjectScan(
                manifestFingerprint: manifestFP,
                files: Self.collectFingerprints(in: filesDir),
                hashes: manifest,
                manifest: manifest
            )
        } else {
            cache[projectID] = nil
        }
    }

    func invalidate(projectID: Int64) {
        cache[projectID] = nil
    }

    private static func fingerprint(of url: URL) -> FileFingerprint? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]),
              values.isRegularFile == true else { return nil }
        return FileFingerprint(mtime: values.contentModificationDate, size: Int64(values.fileSize ?? 0))
    }

    private static func collectFingerprints(in repository: URL) -> [String: FileFingerprint] {
        var result: [String: FileFingerprint] = [:]
        let manager = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        let entries = (try? manager.contentsOfDirectory(at: repository, includingPropertiesForKeys: keys)) ?? []
        for entry in entries {
            let values = try? entry.resourceValues(forKeys: Set(keys))
            let size = values?.fileSize ?? .max
            guard values?.isRegularFile == true, size <= ProjectConfigFiles.maximumTopLevelFileSize else { continue }
            result[entry.lastPathComponent] = FileFingerprint(mtime: values?.contentModificationDate, size: Int64(size))
        }
        for folder in ProjectConfigFiles.folders {
            let base = repository.appending(path: folder)
            var isDirectory: ObjCBool = false
            guard manager.fileExists(atPath: base.path, isDirectory: &isDirectory) else { continue }
            if !isDirectory.boolValue {
                if let fp = fingerprint(of: base) { result[folder] = fp }
                continue
            }
            let basePathCount = base.standardizedFileURL.path.count + 1
            let enumerator = manager.enumerator(at: base, includingPropertiesForKeys: keys)
            while let url = enumerator?.nextObject() as? URL {
                let values = try? url.resourceValues(forKeys: Set(keys))
                guard values?.isRegularFile == true else { continue }
                let relative = folder + "/" + url.standardizedFileURL.path.dropFirst(basePathCount)
                result[relative] = FileFingerprint(mtime: values?.contentModificationDate, size: Int64(values?.fileSize ?? 0))
            }
        }
        return result
    }

    private static func sha256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

extension DaemonWorkspace {
    func remoteHost(_ destination: String) -> RemoteHost {
        RemoteHost(client: SSHClient(destination: destination, runner: app.runner))
    }

    func git(for project: Project) -> GitClient? {
        connection.git(for: project)
    }

    func git(forAgent agent: Agent) -> GitClient? {
        guard let project = try? database.project(id: agent.projectId) else { return nil }
        return git(for: project)
    }

    func shellDestination(for project: Project?) -> String? {
        connection.destination ?? project?.host
    }

    func isRemote(_ agent: Agent) -> Bool {
        connection.isRemote || (((try? database.project(id: agent.projectId)) ?? nil)?.isRemote ?? false)
    }

    func openRemoteShell(at directory: URL, forAgent agent: Agent) {
        let project = (try? database.project(id: agent.projectId)) ?? nil
        guard let destination = shellDestination(for: project) else { return }
        let command = "exec /usr/bin/ssh -t -- " + ShellQuote.quote(destination) + " " + ShellQuote.quote("cd -- " + ShellQuote.quote(directory.path) + " && exec \"${SHELL:-/bin/sh}\" -l")
        let file = FileManager.default.temporaryDirectory.appending(path: "saturn-ssh-\(UUID().uuidString.prefix(8)).command")
        do {
            try ("#!/bin/sh\nrm -f -- \"$0\"\n" + command + "\n").write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
            NSWorkspace.shared.open(file)
        } catch {
            alert = AppAlert(title: "Couldn’t open a terminal on \(SSHDestination.displayName(destination))", message: error.localizedDescription)
        }
    }

    func pullRemoteFiles(_ project: Project) async throws {
        await pullConfigFiles(project)
        if let id = project.id { await remoteSyncScanner.invalidate(projectID: id) }
        reloadConfig(for: project)
    }

    func pullAllRemoteFiles() async {
        guard connection.isRemote else { return }
        for project in openProjects {
            await pullConfigFiles(project)
            if let id = project.id { await remoteSyncScanner.invalidate(projectID: id) }
            reloadConfig(for: project)
        }
    }

    func syncRemoteFiles(_ project: Project) async throws {
        guard connection.isRemote, let id = project.id else { return }
        let cacheRoot = app.clientPaths.replicaFiles(connection.id)
        let scanner = remoteSyncScanner
        guard let diff = await Task.detached(priority: .utility, operation: {
            await scanner.scan(projectID: id, cacheRoot: cacheRoot)
        }).value, !diff.isEmpty else { return }

        for (relativePath, data) in diff.uploads {
            _ = try await connection.send(CodeCommands.WriteFile(path: project.url.appending(path: relativePath).path, data: data))
        }
        for relativePath in diff.removals {
            _ = try await connection.send(CodeCommands.RemoveItem(path: project.url.appending(path: relativePath).path))
        }
        try await Task.detached(priority: .utility) {
            try await scanner.recordUploaded(projectID: id, cacheRoot: cacheRoot, manifest: diff.updatedManifest)
        }.value
        reloadConfig(for: project)
    }

    func startRemoteFileSync() {
        remoteSyncTask?.cancel()
        remoteSyncTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                if self.connection.isRemote, self.connection.isConnected {
                    let projects = self.openProjects
                    for project in projects {
                        guard !Task.isCancelled, let id = project.id else { continue }
                        do {
                            try await self.syncRemoteFiles(project)
                            if self.remoteStatuses[id]?.syncError != nil { self.remoteStatuses[id]?.syncError = nil }
                        } catch {
                            self.remoteStatuses[id, default: RemoteProjectStatus()].syncError = "Couldn’t save changes to the server: \(error.localizedDescription)"
                        }
                    }
                }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func hostCapabilities(for project: Project) -> HostCapabilities? {
        _ = connection.revision
        return (try? database.hostCapabilities(host: project.host)) ?? nil
    }

    func hostName(for project: Project) -> String {
        (shellDestination(for: project)).map(SSHDestination.displayName) ?? "This Mac"
    }

    func recheckHostCapabilities(for project: Project) async {
        guard let id = project.id else { return }
        await command("Couldn’t check \(hostName(for: project))", ProjectCommands.RecheckHostCapabilities(projectID: id))
    }

    func effectiveExpectations(runID: Int64) -> EffectiveExpectations? {
        _ = connection.runsRevision
        return (try? database.effectiveExpectations(runId: runID)) ?? nil
    }

    func specExpectations(atPath path: String) -> EffectiveExpectations? {
        _ = connection.runsRevision
        guard let chatID = specChatID(atPath: path),
              let runID = ((try? database.runs(taskId: chatID)) ?? []).last?.id else { return nil }
        return effectiveExpectations(runID: runID)
    }

    func remoteStatus(for project: Project) -> RemoteProjectStatus {
        project.id.flatMap { remoteStatuses[$0] } ?? RemoteProjectStatus()
    }

    func refreshLegacySSHProject(_ project: Project) {
        guard let id = project.id, let host = project.host else { return }
        remoteStatuses[id] = RemoteProjectStatus(
            error: "This project ran agents over SSH, which Saturn no longer does. Move it to \(SSHDestination.displayName(host))’s Orbit to keep working on it there; its history stays here, read-only."
        )
    }

    func reopen(_ project: Project) async {
        guard let id = project.id else { return }
        await tracking(ActionKey.reconnect(projectID: id)) {
            guard let destination = project.host else {
                await openFolder(project.url)
                return true
            }
            do {
                try await app.openOnServer(destination, path: project.path)
                return true
            } catch {
                alert = AppAlert(title: "Couldn’t open \(project.name) on \(SSHDestination.displayName(destination))", message: error.localizedDescription)
                return false
            }
        }
    }

    func appRunnerHost(for project: Project) async throws -> RemoteAppHost {
        guard let destination = shellDestination(for: project) else { throw RemoteProjectUnsupported("Running the app on the host") }
        let client = SSHClient(destination: destination, runner: app.runner)
        let info: RemoteHostInfo
        if let known = app.remoteHostInfos[destination] {
            info = known
        } else {
            info = try await RemoteHost(client: client).probe()
            app.remoteHostInfos[destination] = info
        }
        return RemoteAppHost(client: client, home: info.home)
    }
}
