import Foundation
import Testing
@testable import SaturnCore

struct StandInServer {
    let root = DaemonTestPaths.shortDirectory("si")
    let helpers: URL
    let installer: RemoteDaemonInstaller

    static let normal = "tee \"$record/input\" | run \"$command\""
    static let systemTools = ["tar": "/usr/bin", "id": "/usr/bin", "cut": "/usr/bin", "head": "/usr/bin", "tail": "/usr/bin", "wc": "/usr/bin", "tr": "/usr/bin", "seq": "/usr/bin", "mkdir": "/bin", "rm": "/bin", "mv": "/bin", "cat": "/bin", "sleep": "/bin"]

    init(onInput: String = normal) throws {
        helpers = root.appending(path: "helpers")
        let tools = root.appending(path: "tools"), home = root.appending(path: "home"), records = root.appending(path: "calls")
        for directory in [tools, home, records, helpers.appending(path: "SaturnCore_SaturnCore.bundle")] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let socket = "\(home.path)/Library/Application Support/Saturn/saturnd.sock"
        for (name, directory) in Self.systemTools {
            try FileManager.default.createSymbolicLink(atPath: "\(tools.path)/\(name)", withDestinationPath: "\(directory)/\(name)")
        }
        var scripts = ["shasum": "exec /usr/bin/shasum \"$@\""]
        scripts["uname"] = "echo arm64"
        scripts["fdesetup"] = "echo 'FileVault is Off.'"
        scripts["pgrep"] = "exit 1"
        scripts["security"] = "echo \"security $*\" >> '\(root.path)/reached'"
        scripts["launchctl"] = """
            echo "launchctl $*" >> '\(root.path)/launchctl'
            case "$1 $2" in
              "bootstrap "*) [ -f "$3" ] || exit 5; /bin/mkdir -p '\(home.path)/Library/Application Support/Saturn'
                /usr/bin/perl -MIO::Socket::UNIX -e 'IO::Socket::UNIX->new(Local => $ARGV[0], Listen => 1) or die' '\(socket)'; : > '\(root.path)/loaded';;
              "print "*dev.monoliti.saturnd) [ -e '\(root.path)/loaded' ];;
            esac
            """
        for (name, body) in scripts { try Self.install(body, at: tools.appending(path: name)) }

        try Self.install("echo '{\"buildVersion\":\"9.9\",\"protocolVersion\":\(SaturnProtocol.version)}'", at: helpers.appending(path: "saturnd"))
        let bytes = Data((0..<300_000).map { _ in UInt8.random(in: 0...255) })
        try bytes.write(to: helpers.appending(path: "SaturnCore_SaturnCore.bundle/data.bin"))

        let ssh = root.appending(path: "ssh")
        try Self.install("""
            record=$(/usr/bin/mktemp -d '\(records.path)/XXXXXXXX')
            printf '%s\\n' "$@" > "$record/arguments"
            while [ "$1" != "--" ]; do shift; done
            command=$3
            run() { cd '\(home.path)' && exec /usr/bin/env -i HOME='\(home.path)' PATH='\(tools.path)' /bin/sh -c "$1"; }
            case "$command" in
              "security -i") command='cat >/dev/null'; \(onInput);;
              *"tar -C"*|*"cat > ~/Library/LaunchAgents"*) \(onInput);;
              *) run "$command";;
            esac
            """, at: ssh)
        installer = RemoteDaemonInstaller(client: SSHClient(destination: "me@stand-in", executable: ssh, controlDirectory: nil), helperDirectory: helpers)
    }

    private static func install(_ body: String, at url: URL) throws {
        try "#!/bin/sh\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    var home: URL { root.appending(path: "home") }
    var state: RemoteDaemonState {
        RemoteDaemonState(uid: 501, home: home.path, architecture: "arm64", hasGUISession: true, isLoaded: false, isListening: false)
    }

    func recorded(_ name: String) throws -> [Data] {
        let records = root.appending(path: "calls")
        return try FileManager.default.contentsOfDirectory(atPath: records.path)
            .compactMap { try? Data(contentsOf: records.appending(path: "\($0)/\(name)")) }
    }

    func text(_ path: String) throws -> String {
        try String(contentsOf: root.appending(path: path), encoding: .utf8)
    }

    func filesContaining(_ text: String) throws -> [URL] {
        try FileManager.default.subpathsOfDirectory(atPath: root.path).map { root.appending(path: $0) }
            .filter { (try? Data(contentsOf: $0))?.range(of: Data(text.utf8)) != nil }
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}

@Suite struct RemoteDaemonInstallPathTests {
    let key = "sk-ant-made-up-0123456789"

    func failure(_ step: () async throws -> Void) async -> CommandError? {
        do {
            try await step()
            return nil
        } catch {
            return error as? CommandError
        }
    }

    func failures(_ server: StandInServer) async -> [CommandError?] {
        [
            await failure { try await server.installer.upload() },
            await failure { try await server.installer.bootstrap(server.state) },
            await failure { try await server.installer.storeAPIKey(key, home: "/Users/me") },
        ]
    }

    func expectKeyOnlyInInput(_ server: StandInServer, errors: [CommandError?] = []) throws {
        let written = try server.filesContaining(key)
        #expect(written.allSatisfy { $0.lastPathComponent == "input" })
        #expect(try !server.recorded("arguments").isEmpty)
        for error in errors.compactMap(\.self) {
            #expect(!"\(error)".contains(key))
            #expect(!error.localizedDescription.contains(key))
        }
        #expect(!FileManager.default.fileExists(atPath: server.root.appending(path: "reached").path))
    }

    @Test func installsAndStoresTheKey() async throws {
        let server = try StandInServer()
        defer { server.remove() }
        let state = try await server.installer.ensureInstalled()

        #expect(state.isLoaded && state.isListening)
        #expect(state.installed == DaemonVersion(protocolVersion: SaturnProtocol.version, buildVersion: "9.9"))
        #expect(state.binaryHash == server.installer.localHash)
        for file in ["saturnd", "SaturnCore_SaturnCore.bundle/data.bin"] {
            #expect(try Data(contentsOf: server.home.appending(path: ".saturn/bin/\(file)")) == Data(contentsOf: server.helpers.appending(path: file)))
        }
        #expect(!FileManager.default.fileExists(atPath: server.home.appending(path: ".saturn/bin.new").path))
        #expect(try server.text("home/Library/LaunchAgents/dev.monoliti.saturnd.plist") == RemoteDaemonInstaller.launchAgentPlist(home: server.home.path))
        #expect(try server.text("launchctl").contains("launchctl bootstrap gui/\(state.uid) \(server.home.path)/Library/LaunchAgents/dev.monoliti.saturnd.plist\n"))

        try await server.installer.storeAPIKey("  \(key)\n", home: "/Users/me")
        let line = "add-generic-password -U -s \"dev.monoliti.Saturn\" -a \"\(SecretKey.anthropicAPIKey.rawValue)\" -T \"/Users/me/.saturn/bin/saturnd\" -w \"\(key)\"\n"
        #expect(try server.recorded("input").contains(Data(line.utf8)))
        #expect(try server.recorded("input").count == 3)
        #expect(try server.filesContaining(key).count == 1)
        try expectKeyOnlyInInput(server)
    }

    @Test func anSSHThatExitsEarlyFailsEachStep() async throws {
        signal(SIGPIPE, SIG_IGN)
        let server = try StandInServer(onInput: "echo 'Connection closed by remote host' >&2; exit 1")
        defer { server.remove() }
        let errors = await failures(server)

        #expect(errors.map(\.?.command) == ["install saturnd on stand-in", "launchctl bootstrap on stand-in", "security add-generic-password on stand-in"])
        #expect(errors.allSatisfy { $0?.result == CommandResult(exitCode: 1, standardOutput: "", standardError: "Connection closed by remote host\n") })
        #expect(errors.allSatisfy { $0?.localizedDescription == "Connection closed by remote host" })
        try expectKeyOnlyInInput(server, errors: errors)
    }

    @Test func anSSHThatCannotConnectFailsEachStepWithItsMessage() async throws {
        signal(SIGPIPE, SIG_IGN)
        let server = try StandInServer(onInput: "/bin/cat >/dev/null; echo 'ssh: connect to host stand-in port 22: Connection refused' >&2; exit 255")
        defer { server.remove() }
        let errors = await failures(server)

        #expect(errors.allSatisfy { $0?.result.exitCode == 255 })
        #expect(errors.allSatisfy { $0?.localizedDescription == "ssh: connect to host stand-in port 22: Connection refused" })
        try expectKeyOnlyInInput(server, errors: errors)
    }

    @Test func aChattySSHDoesNotBlockTheUpload() async throws {
        let server = try StandInServer(onInput: "/usr/bin/head -c 1000000 /dev/zero | /usr/bin/tr '\\0' w >&2; \(StandInServer.normal)")
        defer { server.remove() }
        let state = try await server.installer.ensureInstalled()

        #expect(state.isListening && state.binaryHash == server.installer.localHash)
        try await server.installer.storeAPIKey(key, home: "/Users/me")
        try expectKeyOnlyInInput(server)
    }

    @Test func anErrorFromTheKeyStepNamesTheServerAndNotTheKey() async throws {
        let server = try StandInServer(onInput: "/bin/cat >/dev/null; echo 'security: an error occurred' >&2; exit 0")
        defer { server.remove() }
        let error = await failure { try await server.installer.storeAPIKey(key, home: "/Users/me") }

        #expect(error?.command == "security add-generic-password on stand-in")
        #expect(error?.result == CommandResult(exitCode: 0, standardOutput: "", standardError: "security: an error occurred\n"))
        try expectKeyOnlyInInput(server, errors: [error])
    }

    @Test func aMalformedKeyIsRefusedBeforeAnythingRuns() async throws {
        let server = try StandInServer()
        defer { server.remove() }
        for malformed in ["", "  \n", "\(key)\"", "\(key)\n\(key)"] {
            await #expect {
                try await server.installer.storeAPIKey(malformed, home: "/Users/me")
            } throws: { error in
                error.localizedDescription == "That doesn’t look like an API key."
            }
        }
        #expect(try server.recorded("arguments").isEmpty)
    }
}
