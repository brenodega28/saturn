import Foundation

extension SaturnHost: ProjectManagementHost {
    func wireProjectTools() {
        driver.projectHost = self
    }

    public func performProjectAction(_ action: ProjectAction, on project: Project?) async throws -> String {
        switch action {
        case .open(let path):
            let opened = try await perform(ProjectCommands.Open(path: ProjectAction.expanded(path)))
            return "Opened project “\(opened.name)” (id \(opened.id ?? 0)) at \(opened.path)."
        case .clone(let url, _):
            let destination = action.newFolder?.path ?? ""
            let cloned = try await perform(ProjectCommands.Clone(remote: url, destination: destination))
            return "Cloned \(url) and opened project “\(cloned.name)” (id \(cloned.id ?? 0)) at \(cloned.path)."
        case .create:
            guard let folder = action.newFolder else { throw HandoffError.missing("name") }
            let created = try await createProject(at: folder)
            return "Created project “\(created.name)” (id \(created.id ?? 0)) at \(created.path) with an empty initial commit, and opened it."
        case .rename(_, let name):
            let project = try require(project)
            let newName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            try await perform(ProjectCommands.Rename(projectID: try id(of: project), name: newName))
            return "Renamed project “\(project.name)” to “\(newName)”."
        case .updateSettings(_, let patch):
            let project = try require(project)
            let settings = patch.applied(to: project.settings)
            try await perform(ProjectCommands.UpdateSettings(projectID: try id(of: project), settings: settings))
            let saved = (try database.project(id: try id(of: project)))?.settings ?? settings
            return "Updated project “\(project.name)”’s settings: " + ProjectSettingsPatch.describe(saved, fields: patch) + "."
        case .close:
            let project = try require(project)
            try await perform(ProjectCommands.Close(projectID: try id(of: project)))
            return "Closed project “\(project.name)”. Its chats stay in Saturn and the folder stays at \(project.path)."
        case .forget:
            let project = try require(project)
            try await perform(ProjectCommands.Forget(projectID: try id(of: project)))
            return "Forgot project “\(project.name)”: its chats and history are gone from Saturn; the folder stays at \(project.path)."
        }
    }

    func createProject(at folder: URL) async throws -> Project {
        guard ProjectCreation.isEmptyOrMissing(folder) else {
            throw CommandFailure(code: .failed, message: "\(folder.path) already exists and isn’t empty. Choose another name or folder.")
        }
        guard let git else { throw CommandFailure(code: .failed, message: "Saturn couldn’t find git on \(identity.name).") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await git.run(["init"], in: folder)
        let identity = try await Self.hasGitIdentity(in: folder, git: git) ? [] : ["-c", "user.name=Saturn", "-c", "user.email=saturn@localhost"]
        try await git.run(identity + ["commit", "--allow-empty", "-m", "Initial commit"], in: folder)
        return try await perform(ProjectCommands.Open(path: folder.path))
    }

    static func hasGitIdentity(in folder: URL, git: GitClient) async throws -> Bool {
        let name = (try? await git.run(["config", "user.name"], in: folder)) ?? ""
        let email = (try? await git.run(["config", "user.email"], in: folder)) ?? ""
        return !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func require(_ project: Project?) throws -> Project {
        guard let project else { throw HandoffError.notAllowed("Name the project to change.") }
        return project
    }

    private func id(of project: Project) throws -> Int64 {
        guard let id = project.id else { throw HandoffError.notAllowed("That project isn’t saved in Saturn.") }
        return id
    }
}
