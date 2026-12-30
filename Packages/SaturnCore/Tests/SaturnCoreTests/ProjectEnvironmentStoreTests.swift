import Foundation
import Testing
@testable import SaturnCore

@Suite struct ProjectEnvironmentStoreTests {
    @Test func validatesNames() {
        for name in ["A", "_", "API_KEY", "_PRIVATE", "X1", "DATABASE_URL_2"] {
            #expect(ProjectEnvironmentName.isValid(name), "\(name)")
        }
        for name in ["", "1ABC", "api_key", "API-KEY", "A B", "ÄPI", "KEY=1"] {
            #expect(!ProjectEnvironmentName.isValid(name), "\(name)")
        }
    }

    @Test func inMemoryStoreKeepsProjectsApart() throws {
        let store = InMemoryProjectEnvironmentStore()
        try store.set("one", name: "API_KEY", projectId: 1)
        try store.set("two", name: "API_KEY", projectId: 2)
        try store.set("url", name: "DATABASE_URL", projectId: 1)
        #expect(try store.variables(projectId: 1) == ["API_KEY": "one", "DATABASE_URL": "url"])
        #expect(try store.names(projectId: 1) == ["API_KEY", "DATABASE_URL"])
        try store.remove(name: "API_KEY", projectId: 1)
        #expect(try store.variables(projectId: 1) == ["DATABASE_URL": "url"])
        #expect(try store.variables(projectId: 2) == ["API_KEY": "two"])
        #expect(try store.variables(projectId: 3).isEmpty)
    }

    @Test func inMemoryStoreRejectsInvalidNames() {
        let store = InMemoryProjectEnvironmentStore()
        #expect(throws: ProjectEnvironmentError.invalidName("bad-name")) { try store.set("v", name: "bad-name", projectId: 1) }
        #expect(throws: ProjectEnvironmentError.invalidName("lower")) { try store.remove(name: "lower", projectId: 1) }
    }

    @Test func storeBuildsARedactor() throws {
        let store = InMemoryProjectEnvironmentStore([7: ["API_KEY": "sk-live-1234"]])
        #expect(store.redactor(projectId: 7).redact("key sk-live-1234") == "key [redacted:API_KEY]")
        #expect(store.redactor(projectId: 8).isEmpty)
    }

    @Test func trustedAppsResolveFromTheAppBundle() {
        let fromApp = ProjectEnvironmentTrustedApps.resolve(executable: URL(fileURLWithPath: "/Applications/Saturn.app/Contents/MacOS/Saturn"))
        #expect(fromApp.appPath == "/Applications/Saturn.app")
        #expect(fromApp.daemonPath == "/Applications/Saturn.app/Contents/Helpers/saturnd")
        #expect(fromApp.paths == ["/Applications/Saturn.app", "/Applications/Saturn.app/Contents/Helpers/saturnd", "/Applications/Saturn.app/Contents/MacOS/Saturn"])

        let fromDaemon = ProjectEnvironmentTrustedApps.resolve(executable: URL(fileURLWithPath: "/Applications/Saturn.app/Contents/Helpers/saturnd"))
        #expect(fromDaemon.paths == ["/Applications/Saturn.app", "/Applications/Saturn.app/Contents/Helpers/saturnd"])

        let standalone = ProjectEnvironmentTrustedApps.resolve(executable: URL(fileURLWithPath: "/usr/local/bin/saturnd"))
        #expect(standalone.appPath == nil)
        #expect(standalone.paths == ["/usr/local/bin/saturnd"])
    }

    @Test func trustedAccessIsBuiltFromExistingPaths() {
        let factory: any KeychainAccessFactory = TrustedApplicationAccessFactory()
        #expect(factory.access(label: "test", trustedApplicationPaths: ["/bin/ls", "/usr/bin/true"]) != nil)
        #expect(factory.access(label: "test", trustedApplicationPaths: ["/nonexistent/saturnd"]) == nil)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SATURN_KEYCHAIN_TESTS"] == "1"))
    func keychainStoreRoundTripsOneItemPerProject() throws {
        let store = KeychainProjectEnvironmentStore(
            service: "dev.saturn.project-env.tests.\(UUID().uuidString)",
            trustedApplicationPaths: Bundle.main.executableURL.map { [$0.path] } ?? []
        )
        defer {
            try? store.deleteItem(projectId: 1)
            try? store.deleteItem(projectId: 2)
        }
        try store.set("value-one", name: "API_KEY", projectId: 1)
        try store.set("value-two", name: "OTHER", projectId: 1)
        try store.set("elsewhere", name: "API_KEY", projectId: 2)
        #expect(try store.variables(projectId: 1) == ["API_KEY": "value-one", "OTHER": "value-two"])
        #expect(try store.names(projectId: 2) == ["API_KEY"])
        try store.remove(name: "API_KEY", projectId: 1)
        #expect(try store.variables(projectId: 1) == ["OTHER": "value-two"])
        try store.remove(name: "OTHER", projectId: 1)
        #expect(try store.variables(projectId: 1).isEmpty)
        #expect(throws: ProjectEnvironmentError.invalidName("no")) { try store.set("v", name: "no", projectId: 1) }
    }
}

struct ProjectEnvironmentTouchTests {
    private func makeEnvironment() throws -> (ProjectEnvironment, Int64) {
        let database = try AppDatabase.inMemory()
        let project = try database.openProject(at: FileManager.default.temporaryDirectory)
        return (ProjectEnvironment(store: InMemoryProjectEnvironmentStore(), database: database), project.id!)
    }

    @Test func touchAfterRemoveDropsTheVariable() throws {
        let (environment, projectId) = try makeEnvironment()
        try environment.store.set("v", name: "TOKEN", projectId: projectId)
        _ = try environment.touch(projectId: projectId, name: "TOKEN")
        #expect(try environment.list(projectId: projectId).map(\.name) == ["TOKEN"])
        try environment.store.remove(name: "TOKEN", projectId: projectId)
        let touched = try environment.touch(projectId: projectId, name: "TOKEN")
        #expect(!touched.hasValue)
        #expect(try environment.list(projectId: projectId).isEmpty)
    }

    @Test func touchWithoutValueDropsARequestedVariable() throws {
        let (environment, projectId) = try makeEnvironment()
        _ = try environment.request(projectId: projectId, name: "TOKEN", reason: "needed", requestedBy: "Pilot")
        _ = try environment.touch(projectId: projectId, name: "TOKEN")
        #expect(try environment.list(projectId: projectId).isEmpty)
    }

    @Test func requestWithoutTouchStaysListed() throws {
        let (environment, projectId) = try makeEnvironment()
        _ = try environment.request(projectId: projectId, name: "TOKEN", reason: "needed", requestedBy: "Pilot")
        let listed = try environment.list(projectId: projectId)
        #expect(listed.map(\.name) == ["TOKEN"])
        #expect(listed[0].requested && !listed[0].hasValue)
    }

    @Test func touchWithValueClearsTheRequest() throws {
        let (environment, projectId) = try makeEnvironment()
        _ = try environment.request(projectId: projectId, name: "TOKEN", reason: "needed", requestedBy: "Pilot")
        try environment.store.set("v", name: "TOKEN", projectId: projectId)
        _ = try environment.touch(projectId: projectId, name: "TOKEN")
        let listed = try environment.list(projectId: projectId)
        #expect(listed.count == 1 && listed[0].hasValue && !listed[0].requested)
    }
}
