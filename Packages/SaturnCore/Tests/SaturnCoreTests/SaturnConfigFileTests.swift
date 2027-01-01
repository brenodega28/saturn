import Foundation
import Testing
@testable import SaturnCore

@Suite struct SaturnConfigFileTests {
    static let reported = ["docs.yaml", "checks.yaml", "review.yaml", "permissions.yaml", "specs.yaml", "testing.yaml"]
    static let loaded = reported + ["project.yaml"]

    private func withRepository(_ body: (URL) throws -> Void) throws {
        let repository = FileManager.default.temporaryDirectory
            .appending(path: "saturn-config-file-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: repository, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: repository) }
        try body(repository)
    }

    private func file(_ name: String, in repository: URL) -> URL {
        repository.appending(path: ".saturn").appending(path: name)
    }

    private func put(_ text: String, in name: String, of repository: URL) throws {
        try FileManager.default.createDirectory(at: repository.appending(path: ".saturn"), withIntermediateDirectories: true)
        try text.write(to: file(name, in: repository), atomically: true, encoding: .utf8)
    }

    private func text(of name: String, in repository: URL) throws -> String {
        try String(contentsOf: file(name, in: repository), encoding: .utf8)
    }

    private func expectDefaults(_ config: ProjectConfig) {
        #expect(config.docs == DocsIndex())
        #expect(config.checks == nil)
        #expect(config.review == ReviewPolicy())
        #expect(config.permissions == PermissionsConfig())
        #expect(config.specs == SpecsConfig())
        #expect(config.testing == nil)
        #expect(config.preferences == ProjectPreferences())
        #expect(config.agents.isEmpty)
        #expect(config.migrationNotices.isEmpty)
    }

    @Test func filesLiveInTheSaturnFolder() {
        let repository = URL(filePath: "/repo", directoryHint: .isDirectory)
        #expect(ChecksConfig.file(in: repository).path == "/repo/.saturn/checks.yaml")
        #expect(ReviewPolicy.file(in: repository).path == "/repo/.saturn/review.yaml")
        #expect(PermissionsConfig.file(in: repository).path == "/repo/.saturn/permissions.yaml")
        #expect(SpecsConfig.file(in: repository).path == "/repo/.saturn/specs.yaml")
        #expect(TestingExpectations.file(in: repository).path == "/repo/.saturn/testing.yaml")
        #expect(ProjectPreferences.file(in: repository).path == "/repo/.saturn/project.yaml")
        #expect(OnboardingRecord.file(in: repository).path == "/repo/.saturn/onboarding.yaml")
        #expect(TestingExpectations.relativePath == ".saturn/testing.yaml")
        #expect(OnboardingRecord.relativePath == ".saturn/onboarding.yaml")
    }

    @Test func missingFilesLoadAsDefaultsWithoutIssues() throws {
        try withRepository { repository in
            try FileManager.default.createDirectory(at: repository.appending(path: ".saturn"), withIntermediateDirectories: true)
            let config = ProjectConfigLoader.load(repository: repository)
            expectDefaults(config)
            #expect(config.issues.isEmpty)
            #expect(TestingExpectations.load(repository: repository) == nil)
            #expect(OnboardingRecord.load(repository: repository) == nil)
            #expect(ProjectPreferences.load(repository: repository) == ProjectPreferences())
            #expect(ProjectConfigLoader.loadSpecs(repository: repository) == SpecsConfig())
        }
    }

    @Test(arguments: [
        ("", "Expected to decode Mapping but found Node instead."),
        ("- a\n", "Expected to decode Mapping but found Node instead."),
        ("docs: [", "The given data was not valid YAML."),
    ])
    func unusableFilesLoadAsDefaultsAndAreReportedInOrderExceptPreferences(text: String, message: String) throws {
        try withRepository { repository in
            for name in Self.loaded + ["onboarding.yaml"] { try put(text, in: name, of: repository) }
            let config = ProjectConfigLoader.load(repository: repository)
            expectDefaults(config)
            #expect(config.issues == Self.reported.map { ConfigIssue(file: ".saturn/\($0)", message: message) })
            #expect(TestingExpectations.load(repository: repository) == nil)
            #expect(OnboardingRecord.load(repository: repository) == nil)
            #expect(OnboardingRecord.recordedVersion(in: repository) == 0)
            #expect(ProjectPreferences.load(repository: repository) == ProjectPreferences())
            #expect(ProjectConfigLoader.loadSpecs(repository: repository) == SpecsConfig())
        }
    }

    @Test(arguments: [
        ("docs.yaml", "docs: 5\n", "docs: Expected to decode Sequence but found Node instead."),
        ("checks.yaml", "checks: 5\n", "checks: Expected to decode Sequence but found Node instead."),
        ("review.yaml", "size_guard: 5\n", "size_guard: Expected to decode Mapping but found Node instead."),
        ("permissions.yaml", "profiles: 5\n", "profiles: Expected to decode Sequence but found Node instead."),
        ("specs.yaml", "folder: [a]\n", "folder: Expected to decode Scalar but found Sequence instead."),
        ("testing.yaml", "expectations: 5\n", "expectations: Expected to decode Sequence but found Node instead."),
    ])
    func aWrongFieldIsNamedInTheIssue(name: String, text: String, message: String) throws {
        try withRepository { repository in
            try put(text, in: name, of: repository)
            let config = ProjectConfigLoader.load(repository: repository)
            expectDefaults(config)
            #expect(config.issues == [ConfigIssue(file: ".saturn/\(name)", message: message)])
        }
    }

    @Test func aFolderInPlaceOfAFileIsReportedExceptForPreferences() throws {
        try withRepository { repository in
            for name in Self.loaded {
                try FileManager.default.createDirectory(at: file(name, in: repository), withIntermediateDirectories: true)
            }
            let config = ProjectConfigLoader.load(repository: repository)
            expectDefaults(config)
            #expect(config.issues.map(\.file) == Self.reported.map { ".saturn/\($0)" })
            #expect(config.issues.allSatisfy { !$0.message.isEmpty })
        }
    }

    @Test func validFilesLoad() throws {
        try withRepository { repository in
            try put("docs:\n- path: docs/guide.md\n", in: "docs.yaml", of: repository)
            try put("checks:\n- name: unit\n  kind: test\n  command: swift test\n", in: "checks.yaml", of: repository)
            try put("size_guard:\n  max_lines: 12\n  max_files: 3\n", in: "review.yaml", of: repository)
            try put("version: 2\nprofiles:\n- id: tester\n  name: Mine\n", in: "permissions.yaml", of: repository)
            try put("folder: notes/specs\n", in: "specs.yaml", of: repository)
            try put("expectations: [unit, nonsense]\n", in: "testing.yaml", of: repository)
            try put("branch_prefix: team\n", in: "project.yaml", of: repository)
            try put("version: 3\ncompleted_at: 2026-01-02T03:04:05Z\n", in: "onboarding.yaml", of: repository)
            let config = ProjectConfigLoader.load(repository: repository)
            #expect(config.docs.docs.map(\.title) == ["guide.md"])
            #expect(config.checks?.checks.map(\.command) == ["swift test"])
            #expect(config.review.sizeGuard.maxLines == 12)
            #expect(config.permissions.profiles.map(\.name) == ["Mine"])
            #expect(config.specs.folder == "notes/specs")
            #expect(ProjectConfigLoader.loadSpecs(repository: repository).folder == "notes/specs")
            #expect(config.testing?.expectations == [.unit])
            #expect(TestingExpectations.load(repository: repository) == config.testing)
            #expect(config.preferences.branchPrefix == "team")
            #expect(ProjectPreferences.load(repository: repository) == config.preferences)
            #expect(OnboardingRecord.recordedVersion(in: repository) == 3)
            #expect(config.issues.map(\.file) == [".saturn/testing.yaml"])
        }
    }

    @Test func writingCreatesTheFolderAndTheseExactBytes() throws {
        let long = String(repeating: "word ", count: 40) + "end"
        try withRepository { repository in
            try ProjectConfigLoader.write(DocsIndex(docs: [DocEntry(title: "Guía", path: "docs/guide.md", description: long)]), repository: repository)
            #expect(try text(of: "docs.yaml", in: repository) == "docs:\n- title: Guía\n  path: docs/guide.md\n  description: \(long)\n  readers: all\n  enabled: true\n")
        }
        try withRepository { repository in
            try ProjectConfigLoader.write(ChecksConfig(checks: [CheckDefinition(name: "unit", kind: .test, command: "swift test")]), repository: repository)
            #expect(try text(of: "checks.yaml", in: repository) == "checks:\n- name: unit\n  kind: test\n  command: swift test\n")
        }
        try withRepository { repository in
            try ProjectConfigLoader.write(ReviewPolicy(), repository: repository)
            let written = try text(of: "review.yaml", in: repository)
            #expect(try written == ProjectConfigLoader.encodeYAML(ReviewPolicy()))
            #expect(written.hasPrefix("gates:\n  secrets: true\n  dependencies: true\n"))
            #expect(written.contains("size_guard:\n  max_lines: 400\n  max_files: 25\n"))
        }
        try withRepository { repository in
            let profile = PermissionProfileDefinition(id: "tester", name: "Tester", levels: [.editFiles: .never])
            try ProjectConfigLoader.write(PermissionsConfig(profiles: [profile]), repository: repository)
            #expect(try text(of: "permissions.yaml", in: repository) == """
            version: 2
            profiles:
            - id: tester
              name: Tester
              edit_files: never
              run_shell: never
              network: never
              install_packages: never
              git_push: never
              risky_commands: ask

            """)
        }
        try withRepository { repository in
            try ProjectConfigLoader.write(SpecsConfig(folder: "notes/specs"), repository: repository)
            #expect(try text(of: "specs.yaml", in: repository) == "folder: notes/specs\n")
        }
        try withRepository { repository in
            try ProjectConfigLoader.write(ProjectPreferences(baseBranch: "develop", branchPrefix: "team"), repository: repository)
            #expect(try text(of: "project.yaml", in: repository) == "base_branch: develop\nbranch_prefix: team\n")
        }
        try withRepository { repository in
            let profile = AgentProfile(id: "swift-builder", name: "Swift", kind: .builder)
            try ProjectConfigLoader.write(profile, repository: repository)
            #expect(try text(of: "agents/swift-builder.yaml", in: repository) == ProjectConfigLoader.encodeYAML(profile))
        }
    }

    @Test func writingFailsWhenTheFolderCannotBeCreated() throws {
        try withRepository { repository in
            try "taken".write(to: repository.appending(path: ".saturn"), atomically: true, encoding: .utf8)
            #expect(throws: CocoaError.self) { try ProjectConfigLoader.write(SpecsConfig(), repository: repository) }
            #expect(throws: CocoaError.self) { try ProjectConfigLoader.write(ProjectPreferences(), repository: repository) }
            #expect(try String(contentsOf: repository.appending(path: ".saturn"), encoding: .utf8) == "taken")
        }
    }

    @Test(arguments: loaded)
    func everyLoadedFileIsWatchedByTheCache(name: String) throws {
        let versions = [
            "docs.yaml": ("docs:\n- title: aa\n", "docs:\n- title: bb\n"),
            "checks.yaml": ("max_rounds: 3\n", "max_rounds: 4\n"),
            "review.yaml": ("size_guard:\n  max_lines: 11\n", "size_guard:\n  max_lines: 22\n"),
            "permissions.yaml": ("version: 2\nprofiles:\n- id: aa\n  name: A\n", "version: 2\nprofiles:\n- id: bb\n  name: B\n"),
            "specs.yaml": ("folder: aa\n", "folder: bb\n"),
            "testing.yaml": ("expectations: []\nnotes: aa\n", "expectations: []\nnotes: bb\n"),
            "project.yaml": ("branch_prefix: aa\n", "branch_prefix: bb\n"),
        ]
        let (first, second) = try #require(versions[name])
        try withRepository { repository in
            try FileManager.default.createDirectory(at: repository.appending(path: ".saturn"), withIntermediateDirectories: true)
            let empty = ProjectConfigLoader.load(repository: repository)
            try put(first, in: name, of: repository)
            let created = ProjectConfigLoader.load(repository: repository)
            #expect(created != empty)
            #expect(ProjectConfigLoader.load(repository: repository) == created)
            let handle = try FileHandle(forWritingTo: file(name, in: repository))
            try handle.write(contentsOf: Data(second.utf8))
            try handle.close()
            let edited = ProjectConfigLoader.load(repository: repository)
            #expect(edited != created)
            #expect(edited != empty)
            try FileManager.default.removeItem(at: file(name, in: repository))
            #expect(ProjectConfigLoader.load(repository: repository) == empty)
        }
    }
}
