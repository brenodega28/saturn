import Foundation

final class TranscriptLog {
    let url: URL
    private var handle: FileHandle?

    init(url: URL) {
        self.url = url
    }

    deinit {
        close()
    }

    var isOpen: Bool { handle != nil }

    func append(_ line: String) {
        var data = Data(line.utf8)
        data.append(0x0A)
        if let active = handle {
            do {
                try active.write(contentsOf: data)
                return
            } catch {
                close()
            }
        }
        if let opened = openHandle() {
            handle = opened
            do {
                try opened.write(contentsOf: data)
                return
            } catch {
                close()
            }
        }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url)
        handle = openHandle()
    }

    func close() {
        guard let active = handle else { return }
        handle = nil
        try? active.close()
    }

    func readLines() -> [String] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").map(String.init)
    }

    private func openHandle() -> FileHandle? {
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard FileManager.default.createFile(atPath: url.path, contents: nil) else { return nil }
        }
        guard let opened = try? FileHandle(forWritingTo: url) else { return nil }
        _ = try? opened.seekToEnd()
        return opened
    }
}
