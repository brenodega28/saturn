import Foundation

struct RunningCommand: Sendable {
    let process: Process
    let output: Task<Data, Never>
    let errors: Task<Data, Never>
    private let termination: AsyncStream<Int32>

    init(launching executable: URL, _ arguments: [String], environment: [String: String] = ProcessInfo.processInfo.environment, in directory: URL? = nil, input: Data? = nil) throws {
        let process = Process()
        let outputPipe = Pipe(), errorPipe = Pipe(), inputPipe = input.map { _ in Pipe() }
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = directory
        process.standardInput = inputPipe ?? FileHandle.nullDevice
        process.standardOutput = outputPipe
        process.standardError = errorPipe
        termination = AsyncStream { continuation in
            process.terminationHandler = { finished in
                continuation.yield(finished.terminationStatus)
                continuation.finish()
            }
        }
        try process.run()

        self.process = process
        output = Self.readToEnd(outputPipe.fileHandleForReading)
        errors = Self.readToEnd(errorPipe.fileHandleForReading)
        if let input, let inputPipe { Self.write(input, to: inputPipe.fileHandleForWriting) }
    }

    func exitCode() async -> Int32 {
        for await status in termination { return status }
        return -1
    }

    func result(exitCode: Int32) async -> CommandResult {
        CommandResult(
            exitCode: exitCode,
            standardOutput: String(decoding: await output.value, as: UTF8.self),
            standardError: String(decoding: await errors.value, as: UTF8.self)
        )
    }

    private static func readToEnd(_ handle: FileHandle) -> Task<Data, Never> {
        let chunks = AsyncStream<Data> { continuation in
            handle.readabilityHandler = { _ in
                let chunk = handle.availableData
                if chunk.isEmpty {
                    handle.readabilityHandler = nil
                    continuation.finish()
                } else {
                    continuation.yield(chunk)
                }
            }
        }
        return Task { await chunks.reduce(into: Data()) { $0.append($1) } }
    }

    private static func write(_ input: Data, to handle: FileHandle) {
        _ = fcntl(handle.fileDescriptor, F_SETNOSIGPIPE, 1)
        Thread {
            try? handle.write(contentsOf: input)
            try? handle.close()
        }.start()
    }
}
