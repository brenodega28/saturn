import Foundation
import Testing
@testable import SaturnCore

@Suite struct AppFrameworkTests {
    func detect(_ command: String, files: [String: String] = [:]) throws -> String? {
        let folder = FileManager.default.temporaryDirectory.appending(path: "saturn-framework-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (path, content) in files {
            let file = folder.appending(path: path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: file, atomically: true, encoding: .utf8)
        }
        return AppFramework.detect(command: command, directory: folder)
    }

    @Test(arguments: [
        ("npx vite --port 3000", "Vite"),
        ("./node_modules/.bin/vite", "Vite"),
        ("npx next@14 dev", "Next"),
        ("python3 manage.py runserver", "Django"),
        ("django-admin runserver", "Django"),
        ("PORT=3000 bin/rails server", "Rails"),
        ("bundle exec rails s", "Rails"),
        ("storybook dev -p 6006", "Storybook"),
        ("npx start-storybook", "Storybook"),
        ("flask --app hello run", "Flask"),
        ("python -m flask run", "Flask"),
        ("swift run server", "Swift"),
        ("cd web && 'vite'", "Vite"),
        ("cargo run", "Rust"),
        ("go run ./cmd/server", "Go"),
    ])
    func readsTheCommand(command: String, name: String) throws {
        #expect(try detect(command) == name)
    }

    @Test(arguments: [
        ("vite.config.ts", "", "Vite"),
        ("next.config.mjs", "", "Next"),
        ("manage.py", "", "Django"),
        ("bin/rails", "", "Rails"),
        ("Gemfile", "source \"https://rubygems.org\"\ngem \"rails\", \"~> 8.0\"\n", "Rails"),
        (".storybook/main.ts", "", "Storybook"),
        ("requirements.txt", "requests\nFlask==3.0\n", "Flask"),
    ])
    func readsTheFilesInTheDirectory(file: String, content: String, name: String) throws {
        #expect(try detect("make dev", files: [file: content]) == name)
    }

    @Test(arguments: ["make dev", "sleep 30", "python3 -m http.server", "swift build", "echo vite", "", " && "])
    func unknownCommandsHaveNoFramework(command: String) throws {
        #expect(try detect(command) == nil)
    }

    @Test func unrelatedFilesHaveNoFramework() throws {
        let files = ["Gemfile": "gem \"rails-i18n\"\n", "requirements.txt": "flask-cors\n", "package.json": "not json"]
        #expect(try detect("npm run dev", files: files) == nil)
    }

    @Test func theCommandWinsOverTheFiles() throws {
        #expect(try detect("storybook dev", files: ["vite.config.ts": ""]) == "Storybook")
    }

    @Test(arguments: ["npm run dev", "pnpm dev", "yarn dev", "npm run dev -- --port 4000"])
    func looksUpPackageScripts(command: String) throws {
        let package = #"{"scripts":{"dev":"npm run serve","serve":"NODE_ENV=development next dev"}}"#
        #expect(try detect(command, files: ["package.json": package]) == "Next")
    }

    @Test(arguments: ["cd web && npm run dev", "npm --prefix web run dev", "pnpm -C web dev"])
    func followsTheCommandIntoAFolder(command: String) throws {
        let files = ["web/package.json": #"{"scripts":{"dev":"vite"}}"#, "manage.py": ""]
        #expect(try detect(command, files: files) == "Vite")
    }

    @Test func scriptsThatCallEachOtherEnd() throws {
        #expect(try detect("npm run a", files: ["package.json": #"{"scripts":{"a":"npm run b","b":"npm run a"}}"#]) == nil)
    }
}
