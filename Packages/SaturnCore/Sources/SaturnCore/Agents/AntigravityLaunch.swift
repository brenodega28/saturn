import Foundation

public enum AntigravityLaunch {
    static let configFolderName = "agy-config"
    static let hookBridgeScriptName = "hook-bridge.sh"

    static let fileWritingTools = [
        "write_file", "write_to_file", "edit_file", "replace_file_content",
        "multi_replace_file_content", "sed_file", "notebook_edit",
    ]
    static let shellTools = ["run_command"]
    static let webTools = ["search_web", "read_url_content"]

    static func rewriteToolNames(in text: String) -> String {
        text.replacingOccurrences(of: "mcp__\(HandoffTool.serverName)__", with: "mcp_\(HandoffTool.serverName)_")
    }

    public static func prepareConfigDirectory(
        at agentDirectory: URL,
        systemPrompt: String,
        mcpEndpoint: MCPEndpoint?,
        hookURL: URL?,
        hasChecks: Bool,
        hasProtectedPaths: Bool,
        policy: PermissionPolicy?,
        mode: PermissionMode
    ) throws -> URL {
        let root = agentDirectory.appending(path: configFolderName, directoryHint: .isDirectory)
        let agentsDir = root.appending(path: ".agents", directoryHint: .isDirectory)
        let rulesDir = agentsDir.appending(path: "rules", directoryHint: .isDirectory)
        let fm = FileManager.default
        try fm.createDirectory(at: rulesDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let ruleContent = "---\ntrigger: always_on\n---\n\n" + rewriteToolNames(in: systemPrompt) + "\n"
        try Data(ruleContent.utf8).write(to: rulesDir.appending(path: "saturn.md"), options: .atomic)

        let mcpFile = agentsDir.appending(path: "mcp_config.json")
        if let mcpEndpoint, !mcpEndpoint.tools.isEmpty {
            let mcpConfig = mcpConfiguration(for: mcpEndpoint)
            try Data(mcpConfig.compactJSON.utf8).write(to: mcpFile, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: mcpFile.path)
        } else {
            try? fm.removeItem(at: mcpFile)
        }

        let hooksFile = agentsDir.appending(path: "hooks.json")
        let bridgeFile = root.appending(path: hookBridgeScriptName)
        if let hookURL, let hooksJSON = hookConfiguration(
            bridgeScript: bridgeFile,
            hasChecks: hasChecks,
            hasProtectedPaths: hasProtectedPaths,
            policy: policy,
            mode: mode
        ) {
            let script = """
            #!/bin/sh
            exec /usr/bin/curl -sS -X POST -H 'Content-Type: application/json' -H 'X-Saturn-Hook-Format: antigravity' --data-binary @- \(ShellQuote.quote(hookURL.absoluteString)) || echo '{}'
            """
            try Data(script.utf8).write(to: bridgeFile, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: bridgeFile.path)
            try Data(hooksJSON.compactJSON.utf8).write(to: hooksFile, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: hooksFile.path)
        } else {
            try? fm.removeItem(at: hooksFile)
            try? fm.removeItem(at: bridgeFile)
        }

        return root
    }

    static func mcpConfiguration(for endpoint: MCPEndpoint) -> JSONValue {
        var toolsMap: [String: JSONValue] = [:]
        for tool in endpoint.orderedTools {
            toolsMap[tool.rawValue] = .object(["eager": .bool(true)])
        }
        return .object([
            "mcpServers": .object([
                HandoffTool.serverName: .object([
                    "serverUrl": .string(endpoint.url.absoluteString),
                    "timeoutSeconds": .number(600),
                    "tools": .object(toolsMap),
                ]),
            ]),
        ])
    }

    static func hookConfiguration(
        bridgeScript: URL,
        hasChecks: Bool,
        hasProtectedPaths: Bool,
        policy: PermissionPolicy?,
        mode: PermissionMode
    ) -> JSONValue? {
        let handler = { (timeout: Int) -> JSONValue in
            .object([
                "type": .string("command"),
                "command": .string(bridgeScript.path),
                "timeout": .number(Double(timeout)),
            ])
        }
        var saturnHook: [String: JSONValue] = [:]
        var guarded: [String] = []
        if hasProtectedPaths { guarded += fileWritingTools }
        if !mode.isSupervised {
            guarded += shellTools
            if policy?.readOnly == true { guarded += fileWritingTools }
        } else if let policy {
            if policy.hasBash { guarded += shellTools }
            if policy.level(.editFiles) != .allow { guarded += fileWritingTools }
            if policy.level(.network) == .ask { guarded += webTools }
        }
        let matcher = guarded.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        if !matcher.isEmpty {
            saturnHook["PreToolUse"] = .array([
                .object([
                    "matcher": .string(matcher.joined(separator: "|")),
                    "hooks": .array([handler(30)]),
                ]),
            ])
        }
        if hasChecks {
            saturnHook["Stop"] = .array([handler(600)])
        }
        guard !saturnHook.isEmpty else { return nil }
        return .object(["saturn": .object(saturnHook)])
    }

    public static func arguments(for launch: ClaudeLaunch) -> [String] {
        var arguments = [
            "--input-format", "stream-json",
            "--output-format", "stream-json",
            "--model", ModelCatalog.cliModelName(for: launch.model),
            "--disable-slash-commands",
        ]
        switch launch.session {
        case .new:
            break
        case .resume(let id):
            arguments += ["--conversation", id]
        }
        if launch.hooks != nil || launch.agyConfigDirectory != nil {
            if launch.mode == .fullAccess || launch.hooks != nil {
                arguments.append("--dangerously-skip-permissions")
            } else {
                arguments += permissionArguments(for: launch.mode)
            }
        } else {
            arguments += permissionArguments(for: launch.mode)
        }
        if let configDirectory = launch.agyConfigDirectory {
            arguments += ["--add-dir", realPath(of: configDirectory)]
        }
        for directory in launch.additionalDirectories {
            arguments += ["--add-dir", realPath(of: directory)]
        }
        arguments += launch.extraArguments
        return arguments
    }

    static func permissionArguments(for mode: PermissionMode) -> [String] {
        switch mode {
        case .fullAccess:
            ["--dangerously-skip-permissions"]
        case .auto:
            ["--mode", "auto"]
        case .autoAcceptEdits:
            ["--mode", "accept-edits"]
        case .supervised:
            ["--settings", #"{"toolPermission":"request-review"}"#]
        }
    }

    public static func userLine(_ text: String, imagePaths: [String] = []) -> String {
        var content = rewriteToolNames(in: text)
        if !imagePaths.isEmpty {
            let list = imagePaths.map { "- \($0)" }.joined(separator: "\n")
            let note = "Attached image\(imagePaths.count == 1 ? "" : "s") saved on disk (inspect with `read_file`):\n\(list)"
            content = content.isEmpty ? note : content + "\n\n" + note
        }
        return JSONValue.object([
            "event": .string("user"),
            "message": .object(["content": .string(content)]),
        ]).compactJSON
    }

    public static func storeAttachments(_ images: [ChatAttachment], in agentDirectory: URL) -> [String] {
        let folder = agentDirectory.appending(path: "attachments", directoryHint: .isDirectory)
        var paths: [String] = []
        for attachment in images {
            guard case .image(let id, _, let fileName, let data) = attachment else { continue }
            let ext = URL(filePath: fileName).pathExtension
            let safeName = ext.isEmpty ? id.uuidString : "\(id.uuidString).\(ext)"
            let url = folder.appending(path: safeName)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if (try? data.write(to: url, options: .atomic)) != nil {
                paths.append(url.path)
            }
        }
        return paths
    }
}
