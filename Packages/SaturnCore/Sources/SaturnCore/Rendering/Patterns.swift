import Foundation

enum Patterns {
    enum ServerLog {
        nonisolated(unsafe) static let escapeSequence = /\u{1B}(?:\[[0-?]*[ -\/]*[@-~]|\][^\u{07}\u{1B}]*(?:\u{07}|\u{1B}\\)?|[@-Z\\-_])/
        nonisolated(unsafe) static let localURL = /(?i)(?:https?:\/\/)?(?:localhost|127\.0\.0\.1|0\.0\.0\.0|\[::1?\]):(\d{2,5})(?!\d)/
        nonisolated(unsafe) static let errorWords = /(?i)\b(?:error|errors|failed|failure|exception|fatal|panic|traceback|eaddrinuse|cannot|unable)\b/
    }

    enum ShellActivity {
        nonisolated(unsafe) static let testCommand = /\b(swift|go|cargo|bun|mix|deno) test\b/
        nonisolated(unsafe) static let jsTestCommand = /\b(npm|yarn|pnpm)( run)? test\b/
        nonisolated(unsafe) static let testRunner = /\b(vitest|pytest|jest|rspec)\b/
        nonisolated(unsafe) static let xcodebuildTest = /\bxcodebuild\b.*\btest\b/
        nonisolated(unsafe) static let buildToolTest = /\b(make|gradle|\.\/gradlew) test\b/

        nonisolated(unsafe) static let xcodebuild = /\bxcodebuild\b/
        nonisolated(unsafe) static let testWord = /\btest\b/
        nonisolated(unsafe) static let buildCommand = /\b(swift|cargo|go) build\b/
        nonisolated(unsafe) static let jsBuildCommand = /\b(npm|yarn|pnpm)( run)? build\b/
        nonisolated(unsafe) static let xcodegen = /\bxcodegen\b/
    }
}
