import Foundation

public enum SaturnSkills {
    public static let pluginName = "saturn"
    public static let rateRepo = "rate-repo"
    public static let rateRepoCommand = "/\(rateRepo)"
    public static let qualifiedRateRepo = "\(pluginName):\(rateRepo)"
    public static let setupTailscale = "setup-tailscale"
    public static let bundledCommands = [rateRepo, setupTailscale]

    static let setupTailscaleGuide = "When the user types `/\(setupTailscale)`, follow the bundled `\(pluginName):\(setupTailscale)` skill to install and sign in Tailscale on the machine you run on."

    public static var bundledSkills: URL? {
        Bundle.module.url(forResource: "Skills", withExtension: nil)
    }

    public static func pluginDirectory(paths: AppPaths) -> URL {
        paths.root.appending(path: "plugins/\(pluginName)", directoryHint: .isDirectory)
    }

    @discardableResult
    public static func installPlugin(paths: AppPaths, skills source: URL? = bundledSkills) throws -> URL {
        let plugin = pluginDirectory(paths: paths)
        var files: [(String, Data)] = [(".claude-plugin/plugin.json", Data(manifest.utf8))]
        if let source {
            files += skillFiles(in: source).map { ("skills/\($0.path)", $0.data) }
        }
        for (path, data) in files {
            let url = plugin.appending(path: path)
            if (try? Data(contentsOf: url)) == data { continue }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        }
        return plugin
    }

    public static func launchArguments(paths: AppPaths) -> [String] {
        guard let plugin = try? installPlugin(paths: paths) else { return [] }
        return ["--plugin-dir", plugin.path]
    }

    public static func isRateRepo(_ text: String) -> Bool {
        let first = text.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: \.isWhitespace).first
        return first.map { [rateRepoCommand, "/" + qualifiedRateRepo].contains(String($0)) } ?? false
    }

    public static func qualifyingCommand(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let first = trimmed.prefix { !$0.isWhitespace }
        guard first.hasPrefix("/"), bundledCommands.contains(String(first.dropFirst())) else { return text }
        return "/\(pluginName):" + trimmed.dropFirst()
    }

    static let manifest = #"{"name":"saturn","version":"1.0.0","description":"Skills that ship with Saturn."}"# + "\n"

    private static func skillFiles(in source: URL) -> [(path: String, data: Data)] {
        let root = source.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        guard let enumerator = FileManager.default.enumerator(at: source, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        return enumerator.compactMap { item -> (String, Data)? in
            guard let url = item as? URL, (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                  let data = try? Data(contentsOf: url) else { return nil }
            let path = url.resolvingSymlinksInPath().standardizedFileURL.path
            guard path.hasPrefix(root) else { return nil }
            return (String(path.dropFirst(root.count)), data)
        }
    }
}
