import SaturnCore
import Foundation

extension DaemonWorkspace {
    func setRoleModel(_ model: String, role kind: AgentKind, in project: Project) {
        let file = ProjectPreferences.file(in: project.url)
        Task {
            await rewriteConfigFile(file, in: project, failure: "Couldn’t save the \(kind.name) model") { text in
                try ModelChoiceEdit.settingRoleModel(model, for: kind, inPreferences: text)
            }
        }
    }

    func setProfileModel(_ model: String, profileID: String, in project: Project) {
        let file = AgentProfile.file(id: profileID, in: project.url)
        Task {
            await rewriteConfigFile(file, in: project, failure: "Couldn’t save the agent’s model") { text in
                guard let text else { throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: AgentProfile.relativePath(id: profileID)]) }
                return try ModelChoiceEdit.settingProfileModel(model, inProfile: text)
            }
        }
    }

    private func rewriteConfigFile(_ file: URL, in project: Project, failure: String, change: (String?) throws -> String) async {
        let files = connection.fileSystem
        do {
            let updated = try change(try await files.readText(file))
            try await files.writeText(updated, to: file)
        } catch {
            alert = AppAlert(title: failure, message: error.localizedDescription)
            return
        }
        if connection.isRemote { await pullConfigFiles(project) }
        reloadConfig(for: project)
    }
}
