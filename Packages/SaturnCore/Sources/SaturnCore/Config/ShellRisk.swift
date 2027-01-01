import Foundation

public struct PermissionNeed: Sendable, Hashable {
    public var capability: PermissionCapability
    public var rule: String
    public var command: String

    public init(capability: PermissionCapability, rule: String, command: String) {
        self.capability = capability
        self.rule = rule
        self.command = command
    }
}

enum ShellRisk {
    static let networkTools: Set<String> = ["curl", "wget", "ssh", "scp", "sftp", "rsync", "nc", "ncat", "netcat", "telnet", "ftp", "http", "https", "xh"]

    static let riskyTools: Set<String> = [
        "rm", "rmdir", "unlink", "shred", "srm", "dd", "truncate", "diskutil", "fdisk", "mkfs",
        "kill", "pkill", "killall", "shutdown", "reboot", "halt", "launchctl",
        "chmod", "chown", "chgrp", "chflags", "crontab", "osascript", "security", "csrutil", "spctl",
    ]

    static let elevators: Set<String> = ["sudo", "doas", "su"]
    static let shells: Set<String> = ["sh", "bash", "zsh", "dash", "ksh", "fish"]
    static let packageManagers: Set<String> = ["npm", "pnpm", "yarn", "bun"]

    static let cloudTools: [String: Int] = [
        "aws": 2, "gcloud": 2, "az": 2,
        "heroku": 1, "fly": 1, "flyctl": 1, "vercel": 1, "netlify": 1, "firebase": 1, "wrangler": 1, "railway": 1,
    ]

    static let subcommandTools: Set<String> = [
        "git", "npm", "pnpm", "yarn", "bun", "npx", "bunx", "docker", "podman", "kubectl", "oc", "helm", "brew",
        "cargo", "go", "pip", "pip3", "pipx", "uv", "poetry", "gem", "bundle", "swift", "xcrun", "terraform", "tofu",
        "pulumi", "systemctl", "defaults", "apt", "apt-get", "yum", "dnf", "zypper", "conda", "mamba", "mas", "port",
        "dotnet", "mix", "composer", "make", "rails", "rake", "twine", "pod", "flit",
    ]

    static let installSubcommands: [String: Set<String>] = {
        let javascript: Set<String> = ["install", "i", "add", "ci", "uninstall", "un", "remove", "rm", "r", "update", "upgrade", "up", "link"]
        let system: Set<String> = ["install", "remove", "purge", "upgrade", "update", "autoremove", "reinstall"]
        return [
            "npm": javascript, "pnpm": javascript, "yarn": javascript, "bun": javascript,
            "pip": ["install", "uninstall", "download"], "pip3": ["install", "uninstall", "download"],
            "uv": ["add", "remove", "sync", "pip", "tool"], "poetry": ["add", "remove", "install", "update"],
            "gem": ["install", "uninstall", "update"], "bundle": ["install", "update", "add", "remove"],
            "cargo": ["add", "remove", "install", "uninstall", "update"], "go": ["get", "install"],
            "brew": ["install", "uninstall", "reinstall", "upgrade", "remove", "rm", "tap", "untap", "update"],
            "apt": system, "apt-get": system, "yum": system, "dnf": system, "zypper": system,
            "conda": ["install", "remove", "update", "create"], "mamba": ["install", "remove", "update", "create"],
            "mas": ["install", "uninstall", "upgrade"], "port": ["install", "uninstall", "upgrade"],
            "pipx": ["install", "uninstall", "upgrade", "reinstall"], "composer": ["install", "require", "remove", "update"],
        ]
    }()

    static let riskySubcommands: [String: Set<String>] = {
        let publishing: Set<String> = ["publish", "unpublish", "deprecate", "dist-tag", "owner", "access", "token", "adduser", "login", "logout"]
        let containers: Set<String> = ["push", "rm", "rmi", "kill", "stop", "login", "logout"]
        let kubernetes: Set<String> = [
            "apply", "delete", "create", "replace", "patch", "scale", "rollout", "drain", "cordon", "uncordon", "edit",
            "label", "annotate", "set", "taint", "exec", "cp", "run", "expose", "autoscale",
        ]
        let terraform: Set<String> = ["apply", "destroy", "import", "state", "taint", "untaint", "force-unlock"]
        return [
            "npm": publishing, "pnpm": publishing, "yarn": publishing, "bun": publishing,
            "cargo": ["publish", "yank", "owner", "login"], "poetry": ["publish"], "uv": ["publish"],
            "gem": ["push", "yank", "owner", "signin"], "twine": ["upload"], "pod": ["trunk"], "flit": ["publish"], "dotnet": ["nuget"],
            "docker": containers, "podman": containers, "kubectl": kubernetes, "oc": kubernetes,
            "helm": ["install", "upgrade", "uninstall", "delete", "rollback", "push"],
            "terraform": terraform, "tofu": terraform,
            "pulumi": ["up", "destroy", "import", "state", "cancel", "refresh"],
            "systemctl": ["start", "stop", "restart", "reload", "enable", "disable", "kill", "mask", "unmask", "daemon-reload", "isolate"],
            "defaults": ["write", "delete", "import", "rename"],
        ]
    }()

    static let containerNamespaces: Set<String> = ["system", "container", "image", "volume", "network", "builder", "buildx", "compose"]
    static let containerNamespaceActions: Set<String> = ["prune", "rm", "remove", "down", "kill", "stop", "push"]

    static let githubWrites: [String: Set<String>] = [
        "pr": ["create", "merge", "close", "edit", "comment", "review", "reopen", "ready", "lock", "unlock"],
        "issue": ["create", "close", "edit", "comment", "delete", "reopen", "transfer", "lock", "unlock", "pin", "unpin", "develop"],
        "release": ["create", "delete", "edit", "upload", "delete-asset"],
        "repo": ["create", "delete", "fork", "rename", "edit", "archive", "unarchive", "sync", "deploy-key"],
        "gist": ["create", "delete", "edit", "rename"],
        "secret": ["set", "delete", "remove"],
        "variable": ["set", "delete"],
        "workflow": ["run", "enable", "disable"],
        "run": ["rerun", "cancel", "delete"],
        "label": ["create", "edit", "delete", "clone"],
        "cache": ["delete"],
        "codespace": ["create", "delete", "stop"],
    ]

    static let gitWrites: Set<String> = [
        "add", "commit", "restore", "mv", "rm", "merge", "rebase", "reset", "checkout", "switch", "cherry-pick", "revert",
        "apply", "am", "pull", "clean", "init", "clone", "notes", "gc", "prune", "submodule", "sparse-checkout", "update-index",
    ]

    static let aliases: [String: String] = ["i": "install", "un": "uninstall", "rm": "uninstall", "r": "uninstall", "remove": "uninstall", "up": "update", "upgrade": "update"]

    static func needs(ofLine line: String, guard writeGuard: WriteGuard, directory: String?, git: GitRunner = .live) -> [PermissionNeed] {
        needs(ofCommands: ShellCommandLine(line).commands, guard: writeGuard, directory: directory, git: git)
    }

    static func needs(ofCommands commands: [ShellCommandLine.Command], guard writeGuard: WriteGuard, directory: String?, git: GitRunner = .live) -> [PermissionNeed] {
        let start = ShellContext(shellDirectory: directory)
        switch writeGuard {
        case .allFiles:
            return needs(ofCommands: commands, writes: .allFiles, directory: directory, context: start)
        case .worktree:
            return needs(ofCommands: commands, writes: .worktree, directory: directory, context: start)
        case .sourceFiles(let repo):
            let targets = SourceTargets(repo: repo)
            let firstPass = needs(ofCommands: commands, writes: .sourceFiles(targets), directory: directory, context: start)
            guard !targets.asked.isEmpty else { return firstPass }
            targets.ignored = git.ignored(targets.asked.sorted(), in: targets.repo)
            return needs(ofCommands: commands, writes: .sourceFiles(targets), directory: directory, context: start)
        }
    }

    static func needsAsync(ofLine line: String, guard writeGuard: WriteGuard, directory: String?, git: GitRunner = .live) async -> [PermissionNeed] {
        await needsAsync(ofCommands: ShellCommandLine(line).commands, guard: writeGuard, directory: directory, git: git)
    }

    static func needsAsync(ofCommands commands: [ShellCommandLine.Command], guard writeGuard: WriteGuard, directory: String?, git: GitRunner = .live) async -> [PermissionNeed] {
        let start = ShellContext(shellDirectory: directory)
        switch writeGuard {
        case .allFiles:
            return needs(ofCommands: commands, writes: .allFiles, directory: directory, context: start)
        case .worktree:
            return needs(ofCommands: commands, writes: .worktree, directory: directory, context: start)
        case .sourceFiles(let repo):
            let targets = SourceTargets(repo: repo)
            let firstPass = needs(ofCommands: commands, writes: .sourceFiles(targets), directory: directory, context: start)
            guard !targets.asked.isEmpty else { return firstPass }
            targets.ignored = await git.ignoredAsync(targets.asked.sorted(), in: targets.repo)
            return needs(ofCommands: commands, writes: .sourceFiles(targets), directory: directory, context: start)
        }
    }

    static func needs(ofLine line: String, writes: WriteCheck, directory: String?, context: ShellContext) -> [PermissionNeed] {
        needs(ofCommands: ShellCommandLine(line).commands, writes: writes, directory: directory, context: context)
    }

    static func needs(ofCommands commands: [ShellCommandLine.Command], writes: WriteCheck, directory: String?, context: ShellContext) -> [PermissionNeed] {
        var context = context
        context.workspace = writes.repo ?? directory
        return commands.flatMap { needs(of: $0, writes: writes, directory: directory, context: &context) }
    }

    static func needs(of command: ShellCommandLine.Command, writes: WriteCheck, directory: String?, context: inout ShellContext) -> [PermissionNeed] {
        defer { context.record(command) }
        return command.redirects.compactMap { redirectNeed($0, writes: writes, directory: directory, context: context) }
            + needs(ofWords: command.words, writes: writes, directory: directory, context: context)
    }

    static func needs(ofWords original: [String], writes: WriteCheck, directory: String?, context: ShellContext) -> [PermissionNeed] {
        guard let words = unwrapped(original), let first = words.first else { return [] }
        let program = basename(first)
        let arguments = Array(words.dropFirst())
        let text = words.joined(separator: " ")
        if program == "xargs" {
            return needs(ofWords: xargsCommand(arguments), writes: writes, directory: directory, context: context.receivingArguments())
        }
        if let script = nestedScript(program, arguments) {
            let inherited = program == "eval" ? context : ShellContext(cwd: context.cwd, shellDirectory: context.shellDirectory)
            return needs(ofLine: script, writes: writes, directory: directory, context: inherited)
        }
        if program == "find" {
            return findNeeds(arguments, text: text, writes: writes, directory: directory, context: context.receivingArguments())
        }
        if program.hasPrefix("python"), arguments.first == "-m", arguments.count > 1, arguments[1] == "pip" {
            return needs(ofWords: ["pip"] + arguments.dropFirst(2), writes: writes, directory: directory, context: context)
        }
        let (capability, rule) = classify(program, arguments, writes: writes, context: context)
        return [PermissionNeed(capability: capability, rule: rule, command: text)]
    }

    static func classify(_ program: String, _ arguments: [String], writes: WriteCheck, context: ShellContext = ShellContext()) -> (PermissionCapability, String) {
        let positional = positional(arguments)
        let sub = positional.first
        if networkTools.contains(program) { return (.network, program) }
        if let paths = changedPaths(program, arguments), context.holdsOnlyTemp(paths) { return (.runShell, key(program, positional)) }
        if riskyTools.contains(program) || program.hasPrefix("mkfs.") { return (.riskyCommands, program) }
        if elevators.contains(program) {
            let target = unwrapped(Array(arguments.drop { $0.hasPrefix("-") }))?.first.map(basename)
            return (.riskyCommands, [program, target].compactMap(\.self).joined(separator: " "))
        }
        if shells.contains(program), positional.isEmpty { return (.riskyCommands, program) }
        if let depth = cloudTools[program] { return (.riskyCommands, ([program] + positional.prefix(depth)).joined(separator: " ")) }
        switch program {
        case "git":
            return git(arguments, writes: writes, context: context)
        case "gh":
            if let rule = github(arguments, positional: positional) { return (.riskyCommands, rule) }
        case "docker", "podman":
            if let sub, containerNamespaces.contains(sub), positional.count > 1, containerNamespaceActions.contains(positional[1]) {
                return (.riskyCommands, "\(program) \(sub) \(positional[1])")
            }
        default:
            break
        }
        if program == "yarn", sub == nil {
            return (.installPackages, "yarn install")
        }
        if let sub, installSubcommands[program]?.contains(sub) == true {
            return (.installPackages, "\(program) \(normalized(sub, for: program))")
        }
        if let sub, riskySubcommands[program]?.contains(sub) == true {
            return (.riskyCommands, "\(program) \(sub)")
        }
        if writes.guardsFiles, let rule = fileChangingRule(program, arguments, positional: positional) {
            guard case .sourceFiles(let targets) = writes, let paths = writtenPaths(program, arguments, positional: positional),
                  targets.allowsWrites(to: paths, directories: program == "mkdir", context: context) else { return (.riskyCommands, rule) }
            return (.runShell, key(program, positional))
        }
        return (.runShell, key(program, positional))
    }

    static func git(_ arguments: [String], writes: WriteCheck, context: ShellContext) -> (PermissionCapability, String) {
        var index = 0
        var directory: String?
        while index < arguments.count, arguments[index].hasPrefix("-") {
            if arguments[index] == "-C", arguments.indices.contains(index + 1) { directory = arguments[index + 1] }
            index += ["-C", "-c", "--git-dir", "--work-tree", "--namespace"].contains(arguments[index]) ? 2 : 1
        }
        guard index < arguments.count else { return (.runShell, "git") }
        let sub = arguments[index]
        let rest = Array(arguments.dropFirst(index + 1))
        let positional = positional(rest)
        let rule = "git \(sub)"
        func has(_ flags: String...) -> Bool { rest.contains { flags.contains($0) } }
        let risky: Bool
        switch sub {
        case "push": return (.gitPush, rule)
        case "reset": risky = has("--hard", "--merge", "--keep")
        case "clean": risky = !has("-n", "--dry-run")
        case "branch": risky = has("-d", "-D", "--delete", "-M", "-f", "--force")
        case "stash": risky = ["drop", "clear"].contains(positional.first ?? "")
        case "worktree": risky = ["remove", "prune"].contains(positional.first ?? "")
        case "tag": risky = has("-d", "--delete")
        case "filter-branch", "filter-repo": risky = true
        case "reflog": risky = ["expire", "delete"].contains(positional.first ?? "")
        case "update-ref": risky = has("-d")
        case "config": risky = has("--global", "--system")
        default: risky = false
        }
        if !risky, let targets = gitTargets(sub, rest, directory: directory), context.holdsOnlyTemp(targets) { return (.runShell, rule) }
        if risky || (writes.guardsFiles && gitChangesFiles(sub, rest: rest, positional: positional)) { return (.riskyCommands, rule) }
        return (.runShell, rule)
    }

    static func gitChangesFiles(_ sub: String, rest: [String], positional: [String]) -> Bool {
        func has(_ flags: String...) -> Bool { rest.contains { flags.contains($0) } }
        switch sub {
        case _ where gitWrites.contains(sub): return true
        case "stash": return !["list", "show"].contains(positional.first ?? "push")
        case "tag": return !positional.isEmpty && !has("-l", "--list")
        case "branch":
            return has("-m", "-M", "-c", "-C", "-u", "--set-upstream-to", "--unset-upstream", "--move", "--copy")
                || (!positional.isEmpty && !has("-l", "--list", "--contains", "--no-contains", "--merged", "--no-merged", "--points-at"))
        case "worktree": return ["add", "remove", "move", "prune", "repair", "lock", "unlock"].contains(positional.first ?? "")
        case "remote": return ["add", "remove", "rm", "rename", "set-url", "set-head", "prune"].contains(positional.first ?? "")
        case "config": return positional.count >= 2 || has("--unset", "--unset-all", "--add", "--replace-all", "--edit", "-e", "--remove-section", "--rename-section")
        default: return false
        }
    }

    static func github(_ arguments: [String], positional: [String]) -> String? {
        guard let group = positional.first else { return nil }
        if group == "api" {
            let method = arguments.firstIndex { $0 == "-X" || $0 == "--method" }.flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1].uppercased() : nil }
            let sendsFields = arguments.contains { ["-f", "-F", "--field", "--raw-field", "--input"].contains($0) || $0.hasPrefix("--method=") || $0.hasPrefix("-X") && $0.count > 2 }
            return (method.map { $0 != "GET" } ?? false) || sendsFields ? "gh api" : nil
        }
        guard positional.count > 1, githubWrites[group]?.contains(positional[1]) == true else { return nil }
        return "gh \(group) \(positional[1])"
    }

    static func fileChangingRule(_ program: String, _ arguments: [String], positional: [String]) -> String? {
        func has(_ flags: String...) -> Bool { arguments.contains { flags.contains($0) } }
        func shortFlag(_ letter: Character) -> Bool { arguments.contains { $0.hasPrefix("-") && !$0.hasPrefix("--") && $0.dropFirst().contains(letter) } }
        switch program {
        case "mv", "cp", "mkdir", "touch", "ln", "install", "patch", "unzip", "split":
            return program
        case "tee":
            return positional.isEmpty ? nil : program
        case "sed", "gsed":
            return shortFlag("i") || arguments.contains { $0.hasPrefix("--in-place") } ? "\(program) -i" : nil
        case "perl":
            return shortFlag("i") ? "perl -i" : nil
        case "tar":
            let mode = arguments.first ?? ""
            let bundled = !mode.hasPrefix("--") && (mode.contains("x") || mode.contains("c"))
            return bundled || has("--extract", "--create", "--get") ? "tar" : nil
        case "prettier":
            return has("--write", "-w") ? "prettier --write" : nil
        case "eslint":
            return has("--fix") ? "eslint --fix" : nil
        case "gofmt", "goimports":
            return has("-w") ? program : nil
        case "black", "rustfmt":
            return has("--check", "--diff") ? nil : program
        case "ruff":
            return (positional.first == "format" && !has("--check", "--diff")) || has("--fix") ? "ruff" : nil
        case "swiftformat":
            return has("--lint", "--dryrun") ? nil : program
        case "swift-format", "clang-format":
            return has("-i", "--in-place") ? program : nil
        case "cargo":
            if positional.first == "fmt" { return has("--check") ? nil : "cargo fmt" }
            return positional.first == "fix" ? "cargo fix" : nil
        case "go":
            return ["fmt", "generate"].contains(positional.first ?? "") ? "go \(positional[0])" : nil
        case "npm", "pnpm", "yarn", "bun":
            return positional.first == "version" ? "\(program) version" : nil
        default:
            return nil
        }
    }

    static func writtenPaths(_ program: String, _ arguments: [String], positional: [String]) -> [String]? {
        switch program {
        case "prettier", "eslint", "gofmt", "goimports", "black", "rustfmt", "swiftformat", "swift-format", "clang-format":
            return operands(arguments)
        case "ruff":
            return Array(operands(arguments).dropFirst(["format", "check"].contains(positional.first ?? "") ? 1 : 0))
        case "install", "patch", "split", "cargo", "go", "npm", "pnpm", "yarn", "bun":
            return nil
        default:
            return changedPaths(program, arguments)
        }
    }

    static func redirectNeed(_ target: String, writes: WriteCheck, directory: String?, context: ShellContext = ShellContext()) -> PermissionNeed? {
        guard !target.hasPrefix("/dev/"), !context.isTemp(target) else { return nil }
        let command = "> \(target)"
        switch writes {
        case .allFiles:
            return PermissionNeed(capability: .riskyCommands, rule: "write files with >", command: command)
        case .sourceFiles(let targets):
            let allowed = !context.receivesArguments && targets.allowsWrite(to: target, context: context)
            return allowed ? nil : PermissionNeed(capability: .riskyCommands, rule: "write files with >", command: command)
        case .worktree:
            break
        }
        guard writesOutside(target, directory: directory) else { return nil }
        return PermissionNeed(capability: .riskyCommands, rule: "write outside the worktree", command: command)
    }

    static func writesOutside(_ target: String, directory: String?) -> Bool {
        if target.hasPrefix("~") || target.hasPrefix("$") { return true }
        guard target.hasPrefix("/") else {
            var depth = 0
            for component in target.split(separator: "/") {
                if component == ".." { depth -= 1 } else if component != "." { depth += 1 }
                if depth < 0 { return true }
            }
            return false
        }
        let path = URL(filePath: target).standardized.path
        var roots = ["/tmp", "/private/tmp", "/var/folders", "/private/var/folders"]
        if let directory {
            roots.append(directory)
            if directory.hasPrefix("/private/") { roots.append(String(directory.dropFirst("/private".count))) } else { roots.append("/private" + directory) }
        }
        return !roots.contains { path == $0 || path.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") }
    }

    static func findNeeds(_ arguments: [String], text: String, writes: WriteCheck, directory: String?, context: ShellContext) -> [PermissionNeed] {
        var found: [PermissionNeed] = []
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            index += 1
            if argument == "-delete" {
                found.append(PermissionNeed(capability: .riskyCommands, rule: "find -delete", command: text))
            } else if ["-exec", "-execdir", "-ok", "-okdir"].contains(argument) {
                var inner: [String] = []
                while index < arguments.count, arguments[index] != ";", arguments[index] != "+" {
                    inner.append(arguments[index])
                    index += 1
                }
                index += 1
                found += needs(ofWords: inner, writes: writes, directory: directory, context: context)
            }
        }
        return found.isEmpty ? [PermissionNeed(capability: .runShell, rule: "find", command: text)] : found
    }

    static func nestedScript(_ program: String, _ arguments: [String]) -> String? {
        if program == "eval" { return arguments.joined(separator: " ") }
        guard shells.contains(program),
              let flag = arguments.firstIndex(where: { $0.hasPrefix("-") && !$0.hasPrefix("--") && $0.contains("c") }),
              arguments.indices.contains(flag + 1) else { return nil }
        return arguments[flag + 1]
    }

    static func xargsCommand(_ arguments: [String]) -> [String] {
        let takesValue: Set<String> = ["-n", "-I", "-L", "-P", "-s", "-d", "-E", "-a", "-J", "-R", "-S"]
        var index = 0
        while index < arguments.count, arguments[index].hasPrefix("-") {
            index += takesValue.contains(arguments[index]) ? 2 : 1
        }
        return Array(arguments.dropFirst(index))
    }

    static func unwrapped(_ original: [String]) -> [String]? {
        var words = original
        while let first = words.first {
            if first.contains("="), first.first.map({ $0.isLetter || $0 == "_" }) == true,
               first.prefix { $0 != "=" }.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) {
                words.removeFirst()
                continue
            }
            switch basename(first) {
            case "{", "}", "!", "if", "elif", "while", "until", "then", "do", "else", "nohup", "stdbuf":
                words.removeFirst()
                if basename(first) == "stdbuf" { words = Array(words.drop { $0.hasPrefix("-") }) }
            case "env":
                words.removeFirst()
                while let flag = words.first, flag.hasPrefix("-") {
                    words.removeFirst()
                    if ["-u", "-C", "-S"].contains(flag), !words.isEmpty { words.removeFirst() }
                }
            case "time":
                words = Array(words.dropFirst().drop { $0.hasPrefix("-") })
            case "command", "builtin", "exec":
                if words.count > 1, ["-v", "-V"].contains(words[1]) { return nil }
                words = Array(words.dropFirst().drop { $0.hasPrefix("-") })
            case "nice":
                words.removeFirst()
                if words.first == "-n" { words.removeFirst(min(2, words.count)) } else if words.first?.hasPrefix("-") == true { words.removeFirst() }
            case "timeout", "gtimeout":
                words.removeFirst()
                while let flag = words.first, flag.hasPrefix("-") {
                    words.removeFirst()
                    if ["-s", "-k", "--signal", "--kill-after"].contains(flag), !words.isEmpty { words.removeFirst() }
                }
                if !words.isEmpty { words.removeFirst() }
            default:
                if words.last == "}" { words.removeLast() }
                return words
            }
        }
        return words
    }

    static func positional(_ arguments: [String]) -> [String] {
        arguments.filter { !$0.hasPrefix("-") }
    }

    static func key(_ program: String, _ positional: [String]) -> String {
        guard subcommandTools.contains(program), let sub = positional.first else { return program }
        return "\(program) \(sub)"
    }

    static func normalized(_ sub: String, for program: String) -> String {
        packageManagers.contains(program) || program == "brew" ? aliases[sub] ?? sub : sub
    }

    static func basename(_ word: String) -> String {
        word.split(separator: "/").last.map(String.init) ?? word
    }
}

extension ShellRisk {
    static func pushesToGit(_ line: String) -> Bool {
        pushesToGit(commands: ShellCommandLine(line).commands)
    }

    static func pushesToGit(commands: [ShellCommandLine.Command]) -> Bool {
        commands.contains { pushesToGit(words: $0.words) }
    }

    static func pushesToGit(words original: [String]) -> Bool {
        guard let words = unwrapped(original), let first = words.first else { return false }
        let program = basename(first)
        let arguments = Array(words.dropFirst())
        if elevators.contains(program) { return pushesToGit(words: Array(arguments.drop { $0.hasPrefix("-") })) }
        if program == "xargs" { return pushesToGit(words: xargsCommand(arguments)) }
        if let script = nestedScript(program, arguments) { return pushesToGit(script) }
        if program == "find" {
            return findNeeds(arguments, text: "", writes: .worktree, directory: nil, context: ShellContext()).contains { $0.capability == .gitPush }
        }
        return program == "git" && git(arguments, writes: .worktree, context: ShellContext()).0 == .gitPush
    }

    static func computesCommandName(_ line: String) -> Bool {
        computesCommandName(commands: ShellCommandLine(line).commands)
    }

    static func computesCommandName(commands: [ShellCommandLine.Command]) -> Bool {
        commands.contains { !$0.holdsValues && computesCommandName(words: $0.words) }
    }

    static func computesCommandName(words original: [String]) -> Bool {
        guard let words = unwrapped(original), let first = words.first else { return false }
        guard !isComputed(first) else { return true }
        let program = basename(first)
        let arguments = Array(words.dropFirst())
        if elevators.contains(program) { return computesCommandName(words: Array(arguments.drop { $0.hasPrefix("-") })) }
        if program == "xargs" { return computesCommandName(words: xargsCommand(arguments)) }
        if let script = nestedScript(program, arguments) { return computesCommandName(script) }
        if program == "find" { return findCommands(arguments).contains { computesCommandName(words: $0) } }
        return program == "git" && isComputed(git(arguments, writes: .worktree, context: ShellContext()).1)
    }

    static func isComputed(_ word: String) -> Bool {
        word.contains { $0 == "$" || $0 == "`" }
    }

    static func findCommands(_ arguments: [String]) -> [[String]] {
        arguments.indices.filter { ["-exec", "-execdir", "-ok", "-okdir"].contains(arguments[$0]) }.map { start in
            Array(arguments[(start + 1)...].prefix { $0 != ";" && $0 != "+" })
        }
    }
}

extension PermissionPolicy {
    func assessAsync(
        tool: String,
        input: JSONValue?,
        directory: String? = nil,
        parsedCommands: [ShellCommandLine.Command]? = nil,
        git: GitRunner = .live
    ) async -> PermissionAssessment? {
        switch tool {
        case "Bash", "Monitor":
            guard let command = input?["command"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !command.isEmpty else { return nil }
            let commands = parsedCommands ?? ShellCommandLine(command).commands
            let needs = await shellNeedsAsync(commands: commands, directory: directory, git: git)
            return PermissionAssessment(request: command, needs: needs)
        default:
            return assess(tool: tool, input: input, directory: directory)
        }
    }

    func shellNeedsAsync(commands: [ShellCommandLine.Command], directory: String? = nil, git: GitRunner = .live) async -> [PermissionNeed] {
        let rawNeeds: [PermissionNeed]
        if case .sourceFiles(let repo) = writeGuard {
            let start = ShellContext(shellDirectory: directory)
            let targets = SourceTargets(repo: repo)
            let firstPass = ShellRisk.needs(ofCommands: commands, writes: .sourceFiles(targets), directory: directory, context: start)
            if targets.asked.isEmpty {
                rawNeeds = firstPass
            } else {
                targets.ignored = await git.ignoredAsync(targets.asked.sorted(), in: targets.repo)
                rawNeeds = ShellRisk.needs(ofCommands: commands, writes: .sourceFiles(targets), directory: directory, context: start)
            }
        } else {
            rawNeeds = ShellRisk.needs(ofCommands: commands, guard: writeGuard, directory: directory, git: git)
        }
        let allowedCommands = self.commands
        return rawNeeds.filter { need in
            !profile.extraCommands.contains { Self.matches(need.command, $0) }
                && !(need.capability == .runShell && allowedCommands.contains { Self.matches(need.command, $0) })
        }
    }
}
