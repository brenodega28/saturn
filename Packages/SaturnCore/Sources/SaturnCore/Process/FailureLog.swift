import Foundation

enum FailureLog {
    static func write(_ message: String) {
        FileHandle.standardError.write(Data("saturnd: \(message)\n".utf8))
    }

    @discardableResult
    static func attempt<Value>(_ action: String, _ body: () throws -> Value) -> Value? {
        do {
            return try body()
        } catch {
            write("Couldn’t \(action): \(error.localizedDescription)")
            return nil
        }
    }
}
