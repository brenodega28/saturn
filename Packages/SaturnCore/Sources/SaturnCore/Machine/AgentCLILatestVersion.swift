import Foundation

public protocol LatestVersionSource: Sendable {
    func latestVersion(of provider: AgentCLI.Provider) async -> String?
}

public struct AgentCLIReleaseFeed: LatestVersionSource {
    public static let claudeReleases = URL(string: "https://downloads.claude.ai/claude-code-releases/")!
    public static let timeout: TimeInterval = 10

    let homeDirectory: URL

    public init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.homeDirectory = homeDirectory
    }

    public func latestVersion(of provider: AgentCLI.Provider) async -> String? {
        switch provider {
        case .claude: await claudeLatest()
        case .antigravity: nil
        }
    }

    func claudeLatest() async -> String? {
        let settings = try? Data(contentsOf: homeDirectory.appending(path: ".claude/settings.json"))
        var request = URLRequest(url: Self.claudeReleases.appending(path: Self.claudeChannel(settings: settings)))
        request.timeoutInterval = Self.timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return Self.version(fromManifest: data)
    }

    public static func claudeChannel(settings: Data?) -> String {
        guard let settings, let root = try? JSONSerialization.jsonObject(with: settings) as? [String: Any],
              root["autoUpdatesChannel"] as? String == "stable" else { return "latest" }
        return "stable"
    }

    public static func version(fromManifest data: Data) -> String? {
        guard let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              text.count < 64, !text.contains("<") else { return nil }
        return AgentCLIVersion.display(in: text)
    }
}
