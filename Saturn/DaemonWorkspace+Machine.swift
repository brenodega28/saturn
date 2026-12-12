import SaturnCore
import Foundation

extension DaemonWorkspace {
    var machineName: String {
        let hostName = connection.environment.hostName.replacing(/\.local$/, with: "")
        return isRemote || hostName.isEmpty ? displayName : hostName
    }

    var machine: MachinePageModel {
        let model = connection.machine
        if model.cacheURL == nil {
            model.bundledBuild = LocalDaemon.bundledBuild
            model.cacheURL = app.clientPaths.replicaFiles(connection.id).appending(path: "machine.json")
        }
        return model
    }

    var machineTerminalLaunch: TerminalLaunch {
        if let destination = connection.destination {
            return .remote(host: destination, directory: connection.environment.homeDirectory)
        }
        return .local(in: NSHomeDirectory())
    }

    func openMachineTerminal() {
        pages.open(.machineTerminal(id), unique: false)
    }

    func addProjectHere() {
        if let destination = connection.destination {
            AppDefaults.store.set(SSHDestination.displayName(destination), forKey: "remoteFolder.lastHost")
            app.isRemoteFolderPresented = true
        } else {
            app.isOpenPanelPresented = true
        }
    }

    func disconnectMachine() {
        guard isRemote else { return }
        connection.stop()
    }

    func reconnectMachine() {
        guard isRemote, !isConnected else { return }
        connection.start()
    }

    func removeMachine() {
        guard isRemote else { return }
        app.removeServer(self)
    }

    func openProjectPage(_ projectID: Int64) {
        pages.openProject(ref(projectID), section: .overview)
    }
}
