import Foundation

func logFailure(_ action: String, _ error: any Error) {
    FileHandle.standardError.write(Data("saturnd: \(action) failed: \(error)\n".utf8))
}

@discardableResult
func logged<T>(_ action: String, _ body: () throws -> T) -> T? {
    do {
        return try body()
    } catch {
        logFailure(action, error)
        return nil
    }
}

@discardableResult
func logged<T>(_ action: String, isolation: isolated (any Actor)? = #isolation, _ body: () async throws -> T) async -> T? {
    do {
        return try await body()
    } catch {
        logFailure(action, error)
        return nil
    }
}
