import Foundation

public enum AppFramework {
    private static let maximumScriptDepth = 3

    private static let namesByProgram: [String: String] = [
        "vite": "Vite",
        "next": "Next",
        "nuxt": "Nuxt",
        "nuxi": "Nuxt",
        "astro": "Astro",
        "remix": "Remix",
        "gatsby": "Gatsby",
        "ng": "Angular",
        "expo": "Expo",
        "webpack": "Webpack",
        "webpack-dev-server": "Webpack",
        "react-scripts": "Create React App",
        "storybook": "Storybook",
        "start-storybook": "Storybook",
        "manage.py": "Django",
        "django": "Django",
        "django-admin": "Django",
        "flask": "Flask",
        "fastapi": "FastAPI",
        "streamlit": "Streamlit",
        "rails": "Rails",
        "artisan": "Laravel",
    ]
    private static let namesByRunTool = ["swift": "Swift", "cargo": "Rust", "go": "Go"]
    private static let configFiles: [(prefix: String, name: String)] = [
        ("next.config.", "Next"),
        ("nuxt.config.", "Nuxt"),
        ("astro.config.", "Astro"),
        ("angular.json", "Angular"),
        ("vite.config.", "Vite"),
        ("manage.py", "Django"),
        ("artisan", "Laravel"),
    ]
    private static let packageManagers: Set<String> = ["npm", "pnpm", "yarn", "bun"]
    private static let directoryFlags: Set<String> = ["--prefix", "-C", "--cwd", "--dir"]
    private static let ignoredPrograms: Set<String> = ["echo", "printf", "export", "mkdir", "rm", "cp", "mv", "sleep"]

    public static func detect(command: String, directory: URL) -> String? {
        detect(command: command, directory: directory, depth: 0)
    }

    private static func detect(command: String, directory: URL, depth: Int) -> String? {
        var folder = directory
        for words in simpleCommands(in: command) {
            if words[0] == "cd" {
                if words.count > 1 { folder = resolve(words[1], in: folder) }
                continue
            }
            if ignoredPrograms.contains(words[0]) { continue }
            if let name = name(inWords: words) ?? name(inPackageScriptOf: words, directory: folder, depth: depth) { return name }
        }
        return name(inFilesOf: folder)
    }

    private static func simpleCommands(in command: String) -> [[String]] {
        command
            .split { ";&|()\n".contains($0) }
            .map { part in
                part.split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) }
            }
            .filter { !$0.isEmpty }
    }

    private static func name(inWords words: [String]) -> String? {
        for (index, word) in words.enumerated() {
            let program = programName(word)
            if let name = namesByProgram[program] { return name }
            if let name = namesByRunTool[program], words.dropFirst(index + 1).first == "run" { return name }
        }
        return nil
    }

    private static func programName(_ word: String) -> String {
        let file = word.split(separator: "/").last.map(String.init) ?? word
        return file.split(separator: "@").first.map(String.init) ?? file
    }

    private static func name(inPackageScriptOf words: [String], directory: URL, depth: Int) -> String? {
        guard depth < maximumScriptDepth, let manager = words.firstIndex(where: { packageManagers.contains($0) }) else { return nil }
        var folder = directory
        var arguments: [String] = []
        var remaining = words.dropFirst(manager + 1)
        while let word = remaining.popFirst() {
            if directoryFlags.contains(word) {
                if let path = remaining.popFirst() { folder = resolve(path, in: folder) }
            } else if !word.hasPrefix("-") {
                arguments.append(word)
            }
        }
        let scripts = packageScripts(in: folder)
        guard let script = arguments.lazy.compactMap({ scripts[$0] }).first else { return nil }
        return detect(command: script, directory: folder, depth: depth + 1)
    }

    private static func packageScripts(in directory: URL) -> [String: String] {
        struct Package: Decodable { var scripts: [String: String]? }
        guard let data = try? Data(contentsOf: directory.appending(path: "package.json")) else { return [:] }
        return (try? JSONDecoder().decode(Package.self, from: data))?.scripts ?? [:]
    }

    private static func name(inFilesOf directory: URL) -> String? {
        let files = Set((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
        if let match = configFiles.first(where: { config in
            config.prefix.hasSuffix(".") ? files.contains { $0.hasPrefix(config.prefix) } : files.contains(config.prefix)
        }) { return match.name }
        if usesRails(directory) { return "Rails" }
        if files.contains(".storybook") { return "Storybook" }
        return pythonFramework(in: directory)
    }

    private static func usesRails(_ directory: URL) -> Bool {
        if FileManager.default.fileExists(atPath: directory.appending(path: "bin/rails").path) { return true }
        return text(of: "Gemfile", in: directory).contains(/(?m)^\s*gem\s*\(?\s*["']rails["']/)
    }

    private static func pythonFramework(in directory: URL) -> String? {
        let requirements = text(of: "requirements.txt", in: directory)
        if requirements.contains(/(?mi)^\s*django\s*(?:$|[\[=<>~!;#])/) { return "Django" }
        if requirements.contains(/(?mi)^\s*flask\s*(?:$|[\[=<>~!;#])/) { return "Flask" }
        return nil
    }

    private static func text(of file: String, in directory: URL) -> String {
        (try? String(contentsOf: directory.appending(path: file), encoding: .utf8)) ?? ""
    }

    private static func resolve(_ path: String, in directory: URL) -> URL {
        let expanded = (path as NSString).expandingTildeInPath
        return expanded.hasPrefix("/") ? URL(fileURLWithPath: expanded, isDirectory: true) : directory.appending(path: expanded, directoryHint: .isDirectory)
    }
}
