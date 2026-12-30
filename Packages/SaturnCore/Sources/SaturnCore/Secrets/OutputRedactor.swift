import Foundation

public struct OutputRedactor: Sendable {
    public static let minimumValueLength = 4

    struct Secret: Sendable {
        let bytes: [UInt8]
        let placeholder: [UInt8]
    }

    let secrets: [Secret]

    public init(values: [String: String]) {
        secrets = values
            .filter { $0.value.utf8.count >= Self.minimumValueLength }
            .map { Secret(bytes: Array($0.value.utf8), placeholder: Array("[redacted:\($0.key)]".utf8)) }
            .sorted { $0.bytes.count != $1.bytes.count ? $0.bytes.count > $1.bytes.count : $0.placeholder.lexicographicallyPrecedes($1.placeholder) }
    }

    public static let none = OutputRedactor(values: [:])

    public var isEmpty: Bool { secrets.isEmpty }

    var longestValue: Int { secrets.first?.bytes.count ?? 0 }

    public func redact(_ text: String) -> String {
        guard !isEmpty else { return text }
        return String(decoding: redact(bytes: Array(text.utf8)), as: UTF8.self)
    }

    public func redact(_ text: String?) -> String? {
        text.map { redact($0) }
    }

    public func redact(_ data: Data) -> Data {
        guard !isEmpty else { return data }
        return Data(redact(bytes: Array(data)))
    }

    public func redact(lines: [String]) -> [String] {
        lines.map { redact($0) }
    }

    public func redactFile(at url: URL) {
        guard !isEmpty, let data = try? Data(contentsOf: url) else { return }
        let redacted = redact(data)
        guard redacted != data else { return }
        try? redacted.write(to: url, options: .atomic)
    }

    public func stream() -> StreamingOutputRedactor {
        StreamingOutputRedactor(redactor: self)
    }

    func redact(bytes: [UInt8]) -> [UInt8] {
        var output: [UInt8] = []
        let end = scan(bytes, upTo: bytes.count, into: &output)
        output.append(contentsOf: bytes[end...])
        return output
    }

    func scan(_ bytes: [UInt8], upTo limit: Int, into output: inout [UInt8]) -> Int {
        output.reserveCapacity(output.count + bytes.count)
        var index = 0
        while index < limit {
            if let secret = match(in: bytes, at: index) {
                output.append(contentsOf: secret.placeholder)
                index += secret.bytes.count
            } else {
                output.append(bytes[index])
                index += 1
            }
        }
        return index
    }

    private func match(in bytes: [UInt8], at index: Int) -> Secret? {
        secrets.first { secret in
            guard index + secret.bytes.count <= bytes.count, bytes[index] == secret.bytes[0] else { return false }
            return bytes[index..<index + secret.bytes.count].elementsEqual(secret.bytes)
        }
    }
}

public struct StreamingOutputRedactor: Sendable {
    let redactor: OutputRedactor
    private var pending: [UInt8] = []

    init(redactor: OutputRedactor) {
        self.redactor = redactor
    }

    public mutating func feed(_ chunk: Data) -> Data {
        guard !redactor.isEmpty else { return chunk }
        pending.append(contentsOf: chunk)
        let safeLimit = pending.count - redactor.longestValue + 1
        guard safeLimit > 0 else { return Data() }
        var output: [UInt8] = []
        let consumed = redactor.scan(pending, upTo: safeLimit, into: &output)
        pending.removeFirst(consumed)
        return Data(output)
    }

    public mutating func finish() -> Data {
        let output = redactor.redact(bytes: pending)
        pending.removeAll()
        return Data(output)
    }
}
