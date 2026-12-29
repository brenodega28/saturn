import SaturnCore
import SaturnUI
import Foundation
import SwiftUI

extension SpecStatus {
    var color: Color {
        switch self {
        case .draft: Theme.info
        case .approved: Theme.paused
        case .inProgress: Theme.warning
        case .done: Theme.successText
        case .rejected: Theme.danger
        }
    }
}

extension DaemonWorkspace {
    var specStore: SpecStore {
        if connection.isRemote, let root = connection.environment.dataDirectory {
            return SpecStore(paths: AppPaths(root: URL(fileURLWithPath: root, isDirectory: true)))
        }
        return SpecStore(paths: app.daemonPaths)
    }

    func specDraftURL(for task: Chat, draftId: String? = nil) -> URL? {
        guard let taskID = task.id else { return nil }
        let url = specStore.draftURL(projectId: task.projectId, taskId: taskID, draftId: draftId)
        guard connection.isRemote else { return url }
        return cachedDaemonFile(.specDraft, id: "\(task.projectId)/\(SpecKey(taskId: taskID, draftId: draftId).stem)", name: url.lastPathComponent, maximumAge: 3)
    }

    func specDraft(for task: Chat, draftId: String? = nil) -> SpecFile? {
        guard let taskID = task.id, let url = specDraftURL(for: task, draftId: draftId), FileManager.default.fileExists(atPath: url.path) else { return nil }
        let document = (try? String(contentsOf: url, encoding: .utf8)).flatMap { try? SpecDocument(markdown: $0) }
        let committed = draftId == nil ? specStore.committedPath(projectId: task.projectId, taskId: taskID) : nil
        return SpecFile(url: url, relativePath: committed, document: document, taskId: taskID, draftId: draftId)
    }

    func openSpec(_ file: SpecFile, in project: Project) {
        if !file.isDraft, let path = file.relativePath {
            openFile(path, in: project)
        } else {
            openSpecScreen(file.url.path, in: project)
        }
    }

    func specTitle(atPath path: String) -> String {
        specDocument(atPath: path)?.title ?? "Spec"
    }

    func specDocument(atPath path: String) -> SpecDocument? {
        (try? String(contentsOf: URL(fileURLWithPath: path), encoding: .utf8)).flatMap { try? SpecDocument(markdown: $0) }
    }

    func specKey(atPath path: String) -> SpecKey? {
        SpecKey(stem: URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent)
    }

    func specChatID(atPath path: String) -> Int64? {
        specKey(atPath: path)?.taskId
    }

    func openSpecTab(for task: Chat, draftId: String? = nil, in project: Project) {
        guard let url = specDraftURL(for: task, draftId: draftId) else { return }
        openSpecScreen(url.path, in: project)
    }

    func specDrafted(projectId: Int64, taskId: Int64) {
        chatRevision += 1
    }

    func closeSpecTabs(chatID: Int64) {
        pages.retain { page in
            guard case .spec(let path, let project) = page.kind, project.daemon == id else { return true }
            return specChatID(atPath: path) != chatID
        }
    }

    func specReview(chatID: Int64, draftID: String? = nil, in project: Project) async -> SpecReviewStatus {
        if project.isRemote { return SpecReviewStatus(reason: SpecReviewError.remote.localizedDescription) }
        let review: SpecReviewStatus
        do {
            review = try await connection.send(ChatCommands.ReviewSpec(chatID: chatID, draftID: draftID))
        } catch {
            return SpecReviewStatus(reason: error.localizedDescription)
        }
        guard connection.isRemote else { return review }
        let failure = "Couldn’t forward the Lavish page from \(displayName) to this Mac, so the spec opens read-only"
        guard review.url != nil else {
            closeSpecTunnel(chatID: chatID)
            return review
        }
        guard let port = review.lavishPort else {
            closeSpecTunnel(chatID: chatID)
            return SpecReviewStatus(reason: "\(failure): the daemon didn’t say which port Lavish uses.")
        }
        guard let tunnel = specTunnel(remotePort: port) else { return SpecReviewStatus(reason: "\(failure).") }
        do {
            let opening = specTunnelOpenings[port] ?? Task { try await tunnel.open() }
            specTunnelOpenings[port] = opening
            defer { specTunnelOpenings[port] = nil }
            let local = try await opening.value
            specTunnelPorts[chatID] = port
            return review.forwarded(to: local)
        } catch {
            return SpecReviewStatus(reason: "\(failure): \(error.localizedDescription)")
        }
    }

    func specTunnel(remotePort: Int) -> SSHPortForward? {
        if let tunnel = specTunnels[remotePort] { return tunnel }
        guard let destination = connection.destination else { return nil }
        let tunnel = SSHPortForward(client: SSHClient(destination: destination, runner: app.runner), remotePort: remotePort)
        specTunnels[remotePort] = tunnel
        return tunnel
    }

    func closeSpecTunnel(chatID: Int64) {
        guard let port = specTunnelPorts.removeValue(forKey: chatID), !specTunnelPorts.values.contains(port) else { return }
        specTunnels.removeValue(forKey: port)?.stop()
    }

    func closeSpecTunnels() {
        specTunnels.values.forEach { $0.stop() }
        specTunnels = [:]
        specTunnelPorts = [:]
    }

    func approveSpec(for task: Chat, draftId: String? = nil) {
        guard let taskID = task.id, !isPending(ActionKey.approveSpec(task)) else { return }
        if task.isClosed {
            alert = AppAlert(title: "Couldn’t approve the spec", message: "This request is closed. Send a message to reopen it first.")
            return
        }
        Task {
            await command("Couldn’t approve the spec", key: ActionKey.approveSpec(task), ChatCommands.ApproveSpec(chatID: taskID, draftID: draftId))
            closeSpecTunnel(chatID: taskID)
            chatRevision += 1
        }
    }

    func denySpec(for chat: Chat, draftId: String? = nil) {
        guard let chatID = chat.id, !isPending(ActionKey.denySpec(chat)) else { return }
        Task {
            await command("Couldn’t deny the spec", key: ActionKey.denySpec(chat), ChatCommands.DenySpec(chatID: chatID, draftID: draftId))
            closeSpecTunnel(chatID: chatID)
            chatRevision += 1
        }
    }

    func updateSpecWorker(for task: Chat, draftId: String? = nil, taskKey: String? = nil, index: Int, role: String? = nil, model: String? = nil) {
        guard let chatID = task.id else { return }
        let command = PendingChatCommands.UpdateSpecWorker(chatID: chatID, draftID: draftId, taskKey: taskKey, index: index, role: role, model: model)
        dispatch("Couldn’t change the crew", key: ActionKey.updateSpecWorker(task, taskKey: taskKey, index: index), command)
    }

    func relayChat(_ relayID: UUID, daemon: DaemonID, request: ChatReadRequest) async {
        guard daemon != id, let target = app.workspace(for: daemon) else { return }
        var answer = RelayedChat(relayID: relayID, daemon: daemon)
        if target.isConnected {
            do {
                answer.text = try await target.send(ChatCommands.Read(request: request))
            } catch {
                answer.error = error.localizedDescription
            }
        } else {
            answer.error = "\(target.displayName) isn’t connected to Saturn right now."
        }
        try? await send(ChatCommands.AnswerRelay(answer: answer))
    }

    var peerName: String {
        connection.destination.map(SSHDestination.displayName) ?? connection.name
    }
}

extension AppModel {
    func shareDaemonPeers() {
        let connected = orderedWorkspaces.filter(\.isConnected)
        for workspace in connected {
            let peers = connected.filter { $0.id != workspace.id }.map { DaemonPeer(id: $0.id, name: $0.peerName) }
            Task { try? await workspace.send(ChatCommands.SetPeers(peers: peers)) }
        }
    }
}
