import Foundation

public enum JSONValue: Sendable, Hashable, Codable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else {
            self = .array(try container.decode([JSONValue].self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    public static func parse(_ text: String) -> JSONValue? {
        JSONUTF8Parser.parse(text)
    }

    public subscript(key: String) -> JSONValue? {
        if case .object(let object) = self { return object[key] }
        return nil
    }

    public var string: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    public var double: Double? {
        if case .number(let value) = self { return value }
        return nil
    }

    public var int: Int? { double.map { Int($0) } }

    public var bool: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    public var array: [JSONValue]? {
        if case .array(let value) = self { return value }
        return nil
    }

    public var object: [String: JSONValue]? {
        if case .object(let value) = self { return value }
        return nil
    }

    public var compactJSON: String {
        JSONUTF8Writer.encode(self)
    }
}

private struct JSONUTF8Parser {
    private static let maxDepth = 256

    private let base: UnsafePointer<UInt8>
    private let end: Int
    private var index: Int

    private init(base: UnsafePointer<UInt8>, count: Int) {
        self.base = base
        self.end = count
        if count >= 3, base[0] == 0xEF, base[1] == 0xBB, base[2] == 0xBF {
            self.index = 3
        } else {
            self.index = 0
        }
    }

    static func parse(_ text: String) -> JSONValue? {
        if let parsed = text.utf8.withContiguousStorageIfAvailable({ parse($0) }) {
            return parsed
        }
        return Array(text.utf8).withUnsafeBufferPointer { parse($0) }
    }

    private static func parse(_ buffer: UnsafeBufferPointer<UInt8>) -> JSONValue? {
        guard let base = buffer.baseAddress, buffer.count > 0 else { return nil }
        var parser = JSONUTF8Parser(base: base, count: buffer.count)
        guard let value = parser.parseValue(depth: 0) else { return nil }
        parser.skipWhitespace()
        return parser.index == parser.end ? value : nil
    }

    @inline(__always)
    private mutating func skipWhitespace() {
        while index < end {
            let byte = base[index]
            if byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D {
                index &+= 1
            } else {
                return
            }
        }
    }

    private mutating func parseValue(depth: Int) -> JSONValue? {
        skipWhitespace()
        guard index < end else { return nil }
        switch base[index] {
        case 0x7B: return parseObject(depth: depth)
        case 0x5B: return parseArray(depth: depth)
        case 0x22: return parseString().map(JSONValue.string)
        case 0x74: return consume4(0x74, 0x72, 0x75, 0x65) ? .bool(true) : nil
        case 0x66: return consumeFalse() ? .bool(false) : nil
        case 0x6E: return consume4(0x6E, 0x75, 0x6C, 0x6C) ? .null : nil
        case 0x2D, 0x30...0x39: return parseNumber().map(JSONValue.number)
        default: return nil
        }
    }

    private mutating func parseObject(depth: Int) -> JSONValue? {
        guard depth < Self.maxDepth else { return nil }
        index &+= 1
        skipWhitespace()
        guard index < end else { return nil }
        if base[index] == 0x7D {
            index &+= 1
            return .object([:])
        }

        var object = [String: JSONValue](minimumCapacity: 4)
        let nextDepth = depth &+ 1
        while true {
            guard index < end, base[index] == 0x22, let key = parseString() else { return nil }
            skipWhitespace()
            guard index < end, base[index] == 0x3A else { return nil }
            index &+= 1
            guard let value = parseValue(depth: nextDepth) else { return nil }
            if object[key] == nil { object[key] = value }
            skipWhitespace()
            guard index < end else { return nil }
            let delimiter = base[index]
            if delimiter == 0x2C {
                index &+= 1
                skipWhitespace()
                continue
            }
            if delimiter == 0x7D {
                index &+= 1
                return .object(object)
            }
            return nil
        }
    }

    private mutating func parseArray(depth: Int) -> JSONValue? {
        guard depth < Self.maxDepth else { return nil }
        index &+= 1
        skipWhitespace()
        guard index < end else { return nil }
        if base[index] == 0x5D {
            index &+= 1
            return .array([])
        }

        var array: [JSONValue] = []
        array.reserveCapacity(4)
        let nextDepth = depth &+ 1
        while true {
            guard let value = parseValue(depth: nextDepth) else { return nil }
            array.append(value)
            skipWhitespace()
            guard index < end else { return nil }
            let delimiter = base[index]
            if delimiter == 0x2C {
                index &+= 1
                continue
            }
            if delimiter == 0x5D {
                index &+= 1
                return .array(array)
            }
            return nil
        }
    }

    private mutating func parseString() -> String? {
        index &+= 1
        let start = index
        while index < end {
            let byte = base[index]
            if byte == 0x22 {
                if index == start {
                    index &+= 1
                    return ""
                }
                let slice = UnsafeBufferPointer(start: base.advanced(by: start), count: index &- start)
                index &+= 1
                return String(decoding: slice, as: UTF8.self)
            }
            if byte == 0x5C {
                return parseEscapedString(start: start)
            }
            if byte < 0x20 {
                return nil
            }
            index &+= 1
        }
        return nil
    }

    private mutating func parseEscapedString(start: Int) -> String? {
        var output: [UInt8] = []
        output.reserveCapacity(max((index &- start) &+ 16, 32))
        if index > start {
            output.append(contentsOf: UnsafeBufferPointer(start: base.advanced(by: start), count: index &- start))
        }

        while true {
            index &+= 1
            guard index < end else { return nil }
            switch base[index] {
            case 0x22: output.append(0x22); index &+= 1
            case 0x5C: output.append(0x5C); index &+= 1
            case 0x2F: output.append(0x2F); index &+= 1
            case 0x62: output.append(0x08); index &+= 1
            case 0x66: output.append(0x0C); index &+= 1
            case 0x6E: output.append(0x0A); index &+= 1
            case 0x72: output.append(0x0D); index &+= 1
            case 0x74: output.append(0x09); index &+= 1
            case 0x75:
                index &+= 1
                guard appendUnicodeEscape(into: &output) else { return nil }
            default:
                return nil
            }

            let chunkStart = index
            while index < end {
                let byte = base[index]
                if byte == 0x22 {
                    if index > chunkStart {
                        output.append(contentsOf: UnsafeBufferPointer(start: base.advanced(by: chunkStart), count: index &- chunkStart))
                    }
                    index &+= 1
                    return String(decoding: output, as: UTF8.self)
                }
                if byte == 0x5C {
                    if index > chunkStart {
                        output.append(contentsOf: UnsafeBufferPointer(start: base.advanced(by: chunkStart), count: index &- chunkStart))
                    }
                    break
                }
                if byte < 0x20 {
                    return nil
                }
                index &+= 1
            }
            guard index < end else { return nil }
        }
    }

    private mutating func appendUnicodeEscape(into output: inout [UInt8]) -> Bool {
        guard let first = parseHex4() else { return false }
        if first >= 0xD800 && first <= 0xDBFF {
            guard index &+ 1 < end, base[index] == 0x5C, base[index &+ 1] == 0x75 else { return false }
            index &+= 2
            guard let second = parseHex4(), second >= 0xDC00 && second <= 0xDFFF else { return false }
            let scalar = 0x10000 &+ ((UInt32(first &- 0xD800) << 10) | UInt32(second &- 0xDC00))
            output.append(UInt8(0xF0 | (scalar >> 18)))
            output.append(UInt8(0x80 | ((scalar >> 12) & 0x3F)))
            output.append(UInt8(0x80 | ((scalar >> 6) & 0x3F)))
            output.append(UInt8(0x80 | (scalar & 0x3F)))
            return true
        }
        if first >= 0xDC00 && first <= 0xDFFF {
            return false
        }
        if first < 0x80 {
            output.append(UInt8(first))
        } else if first < 0x800 {
            output.append(UInt8(0xC0 | (first >> 6)))
            output.append(UInt8(0x80 | (first & 0x3F)))
        } else {
            output.append(UInt8(0xE0 | (first >> 12)))
            output.append(UInt8(0x80 | ((first >> 6) & 0x3F)))
            output.append(UInt8(0x80 | (first & 0x3F)))
        }
        return true
    }

    @inline(__always)
    private mutating func parseHex4() -> UInt16? {
        guard index &+ 4 <= end,
              let d0 = Self.hexValue(base[index]),
              let d1 = Self.hexValue(base[index &+ 1]),
              let d2 = Self.hexValue(base[index &+ 2]),
              let d3 = Self.hexValue(base[index &+ 3]) else { return nil }
        index &+= 4
        return (d0 << 12) | (d1 << 8) | (d2 << 4) | d3
    }

    @inline(__always)
    private static func hexValue(_ byte: UInt8) -> UInt16? {
        switch byte {
        case 0x30...0x39: return UInt16(byte &- 0x30)
        case 0x41...0x46: return UInt16(byte &- 0x37)
        case 0x61...0x66: return UInt16(byte &- 0x57)
        default: return nil
        }
    }

    private mutating func parseNumber() -> Double? {
        let start = index
        var isNegative = false
        if base[index] == 0x2D {
            isNegative = true
            index &+= 1
            guard index < end else { return nil }
        }

        var intValue: UInt64 = 0
        var intDigits = 0
        var hasNonZeroDigit = false

        let first = base[index]
        if first == 0x30 {
            index &+= 1
            if index < end, base[index] >= 0x30 && base[index] <= 0x39 { return nil }
            intDigits = 1
        } else if first >= 0x31 && first <= 0x39 {
            hasNonZeroDigit = true
            intValue = UInt64(first &- 0x30)
            intDigits = 1
            index &+= 1
            while index < end {
                let byte = base[index]
                guard byte >= 0x30 && byte <= 0x39 else { break }
                if intDigits < 15 {
                    intValue = intValue &* 10 &+ UInt64(byte &- 0x30)
                }
                intDigits &+= 1
                index &+= 1
            }
        } else {
            return nil
        }

        var isFloat = false
        if index < end, base[index] == 0x2E {
            isFloat = true
            index &+= 1
            let fracStart = index
            while index < end {
                let byte = base[index]
                guard byte >= 0x30 && byte <= 0x39 else { break }
                if byte != 0x30 { hasNonZeroDigit = true }
                index &+= 1
            }
            guard index > fracStart else { return nil }
        }

        if index < end, base[index] == 0x65 || base[index] == 0x45 {
            isFloat = true
            index &+= 1
            if index < end, base[index] == 0x2B || base[index] == 0x2D {
                index &+= 1
            }
            let expStart = index
            while index < end {
                let byte = base[index]
                guard byte >= 0x30 && byte <= 0x39 else { break }
                index &+= 1
            }
            guard index > expStart else { return nil }
        }

        if !isFloat && intDigits <= 15 {
            if intValue == 0 {
                return isNegative ? -0.0 : 0.0
            }
            let value = Double(intValue)
            return isNegative ? -value : value
        }

        let slice = UnsafeBufferPointer(start: base.advanced(by: start), count: index &- start)
        guard let parsed = Double(String(decoding: slice, as: UTF8.self)), parsed.isFinite else {
            return nil
        }
        if parsed == 0, hasNonZeroDigit {
            return nil
        }
        return parsed
    }

    @inline(__always)
    private mutating func consume4(_ b0: UInt8, _ b1: UInt8, _ b2: UInt8, _ b3: UInt8) -> Bool {
        guard index &+ 4 <= end,
              base[index] == b0,
              base[index &+ 1] == b1,
              base[index &+ 2] == b2,
              base[index &+ 3] == b3 else { return false }
        index &+= 4
        return true
    }

    @inline(__always)
    private mutating func consumeFalse() -> Bool {
        guard index &+ 5 <= end,
              base[index] == 0x66,
              base[index &+ 1] == 0x61,
              base[index &+ 2] == 0x6C,
              base[index &+ 3] == 0x73,
              base[index &+ 4] == 0x65 else { return false }
        index &+= 5
        return true
    }
}

private struct JSONUTF8Writer {
    private var bytes: [UInt8] = []

    static func encode(_ value: JSONValue) -> String {
        var writer = JSONUTF8Writer()
        writer.bytes.reserveCapacity(256)
        guard writer.write(value) else { return "" }
        return String(decoding: writer.bytes, as: UTF8.self)
    }

    private mutating func write(_ value: JSONValue) -> Bool {
        switch value {
        case .string(let text):
            writeString(text)
            return true
        case .number(let number):
            return writeNumber(number)
        case .bool(let flag):
            if flag {
                bytes.append(0x74); bytes.append(0x72); bytes.append(0x75); bytes.append(0x65)
            } else {
                bytes.append(0x66); bytes.append(0x61); bytes.append(0x6C); bytes.append(0x73); bytes.append(0x65)
            }
            return true
        case .null:
            bytes.append(0x6E); bytes.append(0x75); bytes.append(0x6C); bytes.append(0x6C)
            return true
        case .array(let items):
            bytes.append(0x5B)
            for index in items.indices {
                if index != items.startIndex { bytes.append(0x2C) }
                guard write(items[index]) else { return false }
            }
            bytes.append(0x5D)
            return true
        case .object(let object):
            bytes.append(0x7B)
            if object.count == 1, let (key, element) = object.first {
                writeString(key)
                bytes.append(0x3A)
                guard write(element) else { return false }
            } else if object.count > 1 {
                let sorted = object.sorted { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }
                for pos in sorted.indices {
                    if pos != sorted.startIndex { bytes.append(0x2C) }
                    writeString(sorted[pos].key)
                    bytes.append(0x3A)
                    guard write(sorted[pos].value) else { return false }
                }
            }
            bytes.append(0x7D)
            return true
        }
    }

    private mutating func writeString(_ text: String) {
        bytes.append(0x22)
        let written = text.utf8.withContiguousStorageIfAvailable { buffer -> Bool in
            writeEscapedBytes(buffer)
            return true
        }
        if written == nil {
            Array(text.utf8).withUnsafeBufferPointer { writeEscapedBytes($0) }
        }
        bytes.append(0x22)
    }

    private mutating func writeEscapedBytes(_ buffer: UnsafeBufferPointer<UInt8>) {
        guard let base = buffer.baseAddress else { return }
        let count = buffer.count
        var chunkStart = 0
        var i = 0
        while i < count {
            let byte = base[i]
            if byte >= 0x20 && byte != 0x22 && byte != 0x5C {
                i &+= 1
                continue
            }
            if i > chunkStart {
                bytes.append(contentsOf: UnsafeBufferPointer(start: base.advanced(by: chunkStart), count: i &- chunkStart))
            }
            switch byte {
            case 0x22: bytes.append(0x5C); bytes.append(0x22)
            case 0x5C: bytes.append(0x5C); bytes.append(0x5C)
            case 0x08: bytes.append(0x5C); bytes.append(0x62)
            case 0x09: bytes.append(0x5C); bytes.append(0x74)
            case 0x0A: bytes.append(0x5C); bytes.append(0x6E)
            case 0x0C: bytes.append(0x5C); bytes.append(0x66)
            case 0x0D: bytes.append(0x5C); bytes.append(0x72)
            default:
                bytes.append(0x5C)
                bytes.append(0x75)
                bytes.append(0x30)
                bytes.append(0x30)
                bytes.append(Self.hexDigit(byte >> 4))
                bytes.append(Self.hexDigit(byte & 0x0F))
            }
            i &+= 1
            chunkStart = i
        }
        if chunkStart < count {
            bytes.append(contentsOf: UnsafeBufferPointer(start: base.advanced(by: chunkStart), count: count &- chunkStart))
        }
    }

    private mutating func writeNumber(_ number: Double) -> Bool {
        guard number.isFinite else { return false }
        if number == 0 {
            if number.sign == .minus { bytes.append(0x2D) }
            bytes.append(0x30)
            return true
        }
        if number.rounded(.towardZero) == number, number >= -9_007_199_254_740_992, number <= 9_007_199_254_740_992 {
            writeInt64(Int64(number))
            return true
        }
        let description = number.description
        if description.hasSuffix(".0") {
            bytes.append(contentsOf: description.utf8.dropLast(2))
        } else {
            bytes.append(contentsOf: description.utf8)
        }
        return true
    }

    private mutating func writeInt64(_ value: Int64) {
        var remaining: UInt64
        if value < 0 {
            bytes.append(0x2D)
            remaining = UInt64(bitPattern: 0 &- value)
        } else {
            remaining = UInt64(value)
        }
        var digits = (
            UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0),
            UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0),
            UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0),
            UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0)
        )
        withUnsafeMutableBytes(of: &digits) { raw in
            let ptr = raw.bindMemory(to: UInt8.self)
            var count = 0
            repeat {
                ptr[count] = 0x30 &+ UInt8(remaining % 10)
                remaining /= 10
                count &+= 1
            } while remaining > 0
            var i = count &- 1
            while i >= 0 {
                bytes.append(ptr[i])
                i &-= 1
            }
        }
    }

    @inline(__always)
    private static func hexDigit(_ nibble: UInt8) -> UInt8 {
        nibble < 10 ? (0x30 &+ nibble) : (0x57 &+ nibble)
    }
}
