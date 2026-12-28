import Foundation

public enum ToolCheck: Sendable, Hashable, Codable {
    case found(path: URL, version: String)
    case missing
    case broken(path: URL, message: String)

    public var isOK: Bool {
        if case .found = self { return true }
        return false
    }

    public var path: URL? {
        switch self {
        case .found(let path, _), .broken(let path, _): path
        case .missing: nil
        }
    }
}

public enum ProviderStatus: Sendable, Hashable, Codable {
    case notChosen
    case apiKey(isStored: Bool)
    case claudeSignIn(account: String?, isSignedIn: Bool)

    public var mode: ProviderMode? {
        switch self {
        case .notChosen: nil
        case .apiKey: .apiKey
        case .claudeSignIn: .claudeSignIn
        }
    }

    public var isOK: Bool {
        switch self {
        case .notChosen: false
        case .apiKey(let isStored): isStored
        case .claudeSignIn(_, let isSignedIn): isSignedIn
        }
    }
}

public enum AntigravityStatus: Sendable, Hashable, Codable {
    case notInstalled
    case broken(message: String)
    case signedOut(problem: String?)
    case signedIn(account: String?, authMethod: String?, verified: Bool, modelCount: Int, problem: String?)

    public var isSignedIn: Bool {
        if case .signedIn = self { return true }
        return false
    }

    public var isOK: Bool {
        if case .signedIn(_, _, let verified, let modelCount, let problem) = self {
            return verified && modelCount > 0 && problem == nil
        }
        return false
    }

    public var account: String? {
        if case .signedIn(let account, _, _, _, _) = self { return account }
        return nil
    }
}

public struct AntigravityAuthStatus: Sendable, Equatable {
    public let isSignedIn: Bool
    public let account: String?
    public let authMethod: String?

    public init(isSignedIn: Bool, account: String?, authMethod: String?) {
        self.isSignedIn = isSignedIn
        self.account = account
        self.authMethod = authMethod
    }
}

public struct EnvironmentReport: Sendable, Hashable, Codable {
    public let git: ToolCheck
    public let claude: ToolCheck
    public let provider: ProviderStatus
    public var node: ToolCheck?
    public var agy: ToolCheck?
    public var agyModels: [ModelOption]?
    public var agyProblem: String?
    public var agyStatus: AntigravityStatus?

    public init(
        git: ToolCheck,
        claude: ToolCheck,
        provider: ProviderStatus,
        node: ToolCheck? = nil,
        agy: ToolCheck? = nil,
        agyModels: [ModelOption]? = nil,
        agyProblem: String? = nil,
        agyStatus: AntigravityStatus? = nil
    ) {
        self.git = git
        self.claude = claude
        self.provider = provider
        self.node = node
        self.agy = agy
        self.agyModels = agyModels
        self.agyProblem = agyProblem
        self.agyStatus = agyStatus
    }

    public var isClaudeReady: Bool { claude.isOK && provider.isOK }

    public var isAntigravityReady: Bool {
        if let agyStatus {
            return (agy?.isOK ?? false) && agyStatus.isOK
        }
        return (agy?.isOK ?? false) && agyProblem == nil
    }

    public var isReady: Bool { git.isOK && (isClaudeReady || isAntigravityReady) }

    public static let nodeCheckTitle = "Node for Lavish"

    public var nodeWarning: String? {
        Self.nodeWarning(node, required: LavishRuntime.requiredNodeMajor)
    }

    public static func nodeWarning(_ node: ToolCheck?, required: Int) -> String? {
        switch node {
        case nil:
            return nil
        case .missing?:
            return "Node.js isn’t installed, so specs open read-only instead of in Lavish. Install Node \(required) or newer."
        case .broken(_, let message)?:
            return "Node.js didn’t run (\(message)), so specs open read-only instead of in Lavish."
        case .found(_, let version)?:
            guard let major = LavishRuntime.major(of: version), major < required else { return nil }
            return "Node \(version) is older than the \(required) Lavish needs, so specs open read-only. Install Node \(required) or newer."
        }
    }
}

public struct EnvironmentChecker: Sendable {
    private let locator: ToolLocator
    private let runner: CommandRunner
    private let secrets: any SecretStore
    private let mode: ProviderMode?

    public init(locator: ToolLocator, runner: CommandRunner, secrets: any SecretStore, mode: ProviderMode?) {
        self.locator = locator
        self.runner = runner
        self.secrets = secrets
        self.mode = mode
    }

    public func check() async -> EnvironmentReport {
        async let git = checkTool("git", versionArguments: ["--version"])
        async let claude = checkTool("claude", versionArguments: ["--version"])
        async let agy = checkTool("agy", versionArguments: ["--version"])
        async let node = checkTool("node", versionArguments: ["--version"])
        let claudeCheck = await claude
        let agyCheck = await agy
        async let provider = providerStatus(claude: claudeCheck)
        async let agyDiscovery = checkAntigravity(agy: agyCheck)
        let (agyStatus, models, problem) = await agyDiscovery
        return EnvironmentReport(
            git: await git,
            claude: claudeCheck,
            provider: await provider,
            node: await node,
            agy: agyCheck,
            agyModels: models,
            agyProblem: problem,
            agyStatus: agyStatus
        )
    }

    static let antigravitySignedOutMessage = "Antigravity isn’t signed in. Sign in with Google or run `agy login` in Terminal."

    func checkAntigravity(agy: ToolCheck) async -> (status: AntigravityStatus, models: [ModelOption]?, problem: String?) {
        switch agy {
        case .missing:
            return (.notInstalled, nil, nil)
        case .broken(_, let message):
            return (.broken(message: message), nil, nil)
        case .found(let path, _):
            do {
                let statusResult = try await runner.run(path, ["login", "--status"])
                let statusCombined = (statusResult.standardOutput + "\n" + statusResult.standardError).trimmed
                let auth = Self.antigravityAuthStatus(from: statusResult.standardOutput)
                    ?? Self.antigravityAuthStatus(from: statusCombined)

                if let auth, !auth.isSignedIn {
                    return (.signedOut(problem: Self.antigravitySignedOutMessage), nil, Self.antigravitySignedOutMessage)
                }

                if auth == nil, !statusResult.succeeded {
                    let lower = statusCombined.lowercased()
                    if Self.looksLikeAntigravityAuthError(lower) {
                        return (.signedOut(problem: Self.antigravitySignedOutMessage), nil, Self.antigravitySignedOutMessage)
                    }
                    let message = statusCombined.isEmpty ? "Couldn’t check Antigravity sign-in status." : statusCombined
                    return (.broken(message: message), nil, message)
                }

                let modelsResult = try await runner.run(path, ["models"])
                let models = AntigravityModels.parse(modelsResult.standardOutput)
                if modelsResult.succeeded, !models.isEmpty {
                    return (
                        .signedIn(
                            account: auth?.account,
                            authMethod: auth?.authMethod,
                            verified: true,
                            modelCount: models.count,
                            problem: nil
                        ),
                        models,
                        nil
                    )
                }

                let combined = (modelsResult.standardError + "\n" + modelsResult.standardOutput).trimmed
                let lower = combined.lowercased()
                if Self.looksLikeAntigravityAuthError(lower) {
                    if auth?.isSignedIn == true {
                        return (
                            .signedIn(
                                account: auth?.account,
                                authMethod: auth?.authMethod,
                                verified: false,
                                modelCount: 0,
                                problem: Self.antigravitySignedOutMessage
                            ),
                            nil,
                            Self.antigravitySignedOutMessage
                        )
                    }
                    return (.signedOut(problem: Self.antigravitySignedOutMessage), nil, Self.antigravitySignedOutMessage)
                }
                let problem: String
                if !modelsResult.succeeded {
                    problem = combined.isEmpty ? "Couldn’t list Antigravity models." : combined
                } else {
                    problem = "Antigravity returned no available models."
                }
                return (
                    .signedIn(
                        account: auth?.account,
                        authMethod: auth?.authMethod,
                        verified: false,
                        modelCount: 0,
                        problem: problem
                    ),
                    nil,
                    problem
                )
            } catch {
                return (.broken(message: error.localizedDescription), nil, error.localizedDescription)
            }
        }
    }

    private static func looksLikeAntigravityAuthError(_ lower: String) -> Bool {
        lower.contains("authentication")
            || lower.contains("not signed in")
            || lower.contains("not logged in")
            || lower.contains("signed out")
            || lower.contains("logged out")
            || lower.contains("login")
            || lower.contains("sign in")
            || lower.contains("unauthorized")
    }

    public static func antigravityAuthStatus(from output: String) -> AntigravityAuthStatus? {
        let cleaned = stripANSI(output)
        let lines = cleaned
            .split(whereSeparator: \.isNewline)
            .compactMap { raw -> String? in
                let segment = raw.split(separator: "\r").last.map(String.init) ?? String(raw)
                let trimmed = segment.trimmed
                return trimmed.isEmpty ? nil : trimmed
            }

        for line in lines {
            let lower = line.lowercased()
            if lower.contains("not signed in")
                || lower.contains("not logged in")
                || lower.contains("signed out")
                || lower.contains("logged out")
                || lower.contains("no active session")
            {
                return AntigravityAuthStatus(isSignedIn: false, account: nil, authMethod: nil)
            }

            if let match = line.firstMatch(of: /(?i)(?:signed|logged)\s+in(?:\s+as\s+([^\(\n]+?))?(?:\s*\(([^)\n]+)\))?\.?\s*$/) {
                let rawAccount = match.output.1.map { String($0).trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "."))) }
                let account = rawAccount.flatMap { $0.isEmpty ? nil : $0 }
                let rawMethod = match.output.2.map { String($0).trimmed }
                let authMethod = rawMethod.flatMap { $0.isEmpty ? nil : $0 }
                return AntigravityAuthStatus(isSignedIn: true, account: account, authMethod: authMethod)
            }
        }
        return nil
    }

    private static func stripANSI(_ text: String) -> String {
        text.replacing(/\u{001B}\[[0-9;]*[A-Za-z]/, with: "")
    }

    func checkTool(_ name: String, versionArguments: [String]) async -> ToolCheck {
        guard let path = locator.locate(name) else { return .missing }
        do {
            let result = try await runner.run(path, versionArguments)
            guard result.succeeded else {
                return .broken(path: path, message: (result.standardError + result.standardOutput).trimmed)
            }
            return .found(path: path, version: Self.version(from: result.standardOutput))
        } catch {
            return .broken(path: path, message: error.localizedDescription)
        }
    }

    func providerStatus(claude: ToolCheck) async -> ProviderStatus {
        switch mode {
        case nil:
            return .notChosen
        case .apiKey:
            let key = (try? secrets.read(.anthropicAPIKey)) ?? nil
            return .apiKey(isStored: !(key?.trimmed.isEmpty ?? true))
        case .claudeSignIn:
            let signInRunner = CommandRunner(environment: ProviderMode.claudeSignIn.environment(base: runner.environment, apiKey: nil))
            guard case .found(let path, _) = claude,
                  let result = try? await signInRunner.run(path, ["auth", "status", "--json"]),
                  let status = Self.claudeAuthStatus(from: result.standardOutput)
            else {
                return .claudeSignIn(account: nil, isSignedIn: false)
            }
            let isSignedIn = status.loggedIn && status.authMethod != "api_key"
            return .claudeSignIn(account: isSignedIn ? status.email : nil, isSignedIn: isSignedIn)
        }
    }

    struct ClaudeAuthStatus: Decodable, Equatable {
        let loggedIn: Bool
        let authMethod: String?
        let email: String?
    }

    static func claudeAuthStatus(from output: String) -> ClaudeAuthStatus? {
        try? JSONDecoder().decode(ClaudeAuthStatus.self, from: Data(output.utf8))
    }

    static func version(from output: String) -> String {
        let firstLine = output.trimmed.split(separator: "\n").first.map(String.init) ?? ""
        let pattern = /\d+(\.\d+)+/
        return firstLine.firstMatch(of: pattern).map { String($0.output.0) } ?? firstLine
    }
}
