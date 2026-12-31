import Foundation

public struct MarkdownListItem: Sendable, Hashable {
    public var text: String
    public var depth: Int
    public var number: Int?
    public var isChecked: Bool?

    public init(text: String, depth: Int = 0, number: Int? = nil, isChecked: Bool? = nil) {
        self.text = text
        self.depth = depth
        self.number = number
        self.isChecked = isChecked
    }
}

public enum MarkdownTableAlignment: Sendable, Hashable {
    case leading
    case center
    case trailing
}

public indirect enum MarkdownBlock: Sendable, Hashable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case list(ordered: Bool, items: [MarkdownListItem])
    case quote([MarkdownBlock])
    case code(language: String?, code: String, isClosed: Bool)
    case table(header: [String], alignments: [MarkdownTableAlignment], rows: [[String]])
    case rule
}

public enum MarkdownParser {
    public static func blocks(_ text: String) -> [MarkdownBlock] {
        var parser = LineParser(lines: splitLines(text))
        return parser.parse()
    }

    static func splitLines(_ text: Substring) -> [String] {
        var lines: [String] = []
        let utf8 = text.utf8
        let end = utf8.endIndex
        var lineStart = utf8.startIndex
        var i = lineStart
        while i < end {
            if utf8[i] == 0x0A { // '\n'
                var lineEnd = i
                if lineEnd > lineStart {
                    let prev = utf8.index(before: lineEnd)
                    if utf8[prev] == 0x0D { lineEnd = prev }
                }
                lines.append(String(text[lineStart..<lineEnd]))
                i = utf8.index(after: i)
                lineStart = i
            } else {
                i = utf8.index(after: i)
            }
        }
        lines.append(String(text[lineStart..<end]))
        return lines
    }

    static func splitLines(_ text: String) -> [String] {
        splitLines(text[...])
    }

    static func splitLinesWithOffsets(_ text: Substring) -> (lines: [String], utf8Starts: [Int]) {
        var lines: [String] = []
        var starts: [Int] = []
        let utf8 = text.utf8
        let base = utf8.startIndex
        let end = utf8.endIndex
        var lineStart = base
        var lineStartOffset = 0
        var offset = 0
        var i = base
        while i < end {
            if utf8[i] == 0x0A {
                var lineEnd = i
                if lineEnd > lineStart {
                    let prev = utf8.index(before: lineEnd)
                    if utf8[prev] == 0x0D { lineEnd = prev }
                }
                lines.append(String(text[lineStart..<lineEnd]))
                starts.append(lineStartOffset)
                i = utf8.index(after: i)
                offset += 1
                lineStart = i
                lineStartOffset = offset
            } else {
                i = utf8.index(after: i)
                offset += 1
            }
        }
        lines.append(String(text[lineStart..<end]))
        starts.append(lineStartOffset)
        return (lines, starts)
    }

    static func cells(_ line: String) -> [String] {
        var row = line.trimmingCharacters(in: .whitespaces)
        if row.hasPrefix("|") { row.removeFirst() }
        if row.hasSuffix("|"), !row.hasSuffix("\\|") { row.removeLast() }
        var cells: [String] = []
        var current = ""
        var isEscaped = false
        for character in row {
            if isEscaped {
                current.append(character == "|" ? "|" : "\\\(character)")
                isEscaped = false
            } else if character == "\\" {
                isEscaped = true
            } else if character == "|" {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(character)
            }
        }
        if isEscaped { current.append("\\") }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    static func alignments(_ line: String) -> [MarkdownTableAlignment]? {
        let parts = cells(line)
        guard !parts.isEmpty else { return nil }
        var result: [MarkdownTableAlignment] = []
        result.reserveCapacity(parts.count)
        for part in parts {
            let utf8 = part.utf8
            guard !utf8.isEmpty else { return nil }
            var i = utf8.startIndex
            let end = utf8.endIndex
            let leading = utf8[i] == 0x3A // ':'
            if leading { i = utf8.index(after: i) }
            var dashCount = 0
            while i < end, utf8[i] == 0x2D { // '-'
                dashCount += 1
                i = utf8.index(after: i)
            }
            guard dashCount >= 1 else { return nil }
            var trailing = false
            if i < end, utf8[i] == 0x3A {
                trailing = true
                i = utf8.index(after: i)
            }
            guard i == end else { return nil }
            switch (leading, trailing) {
            case (true, true): result.append(.center)
            case (false, true): result.append(.trailing)
            default: result.append(.leading)
            }
        }
        return result
    }
}

public struct IncrementalMarkdownParser: Sendable {
    private var committedBlocks: [MarkdownBlock] = []
    private var committedBytes: [UInt8] = []

    public init() {}

    public var committedPrefixByteCount: Int { committedBytes.count }

    public func matchesPrefix(of text: String) -> Bool {
        guard !committedBytes.isEmpty else { return false }
        let needed = committedBytes.count
        let utf8 = text.utf8
        guard utf8.count >= needed else { return false }
        if let matched = utf8.withContiguousStorageIfAvailable({ buf -> Bool in
            committedBytes.withUnsafeBufferPointer { prefix in
                memcmp(buf.baseAddress!, prefix.baseAddress!, needed) == 0
            }
        }) {
            return matched
        }
        return utf8.prefix(needed).elementsEqual(committedBytes)
    }

    public mutating func parse(_ text: String) -> [MarkdownBlock] {
        if !committedBytes.isEmpty && !matchesPrefix(of: text) {
            committedBlocks.removeAll(keepingCapacity: true)
            committedBytes.removeAll(keepingCapacity: true)
        }
        let utf8 = text.utf8
        let tailStart = utf8.index(utf8.startIndex, offsetBy: committedBytes.count)
        let tail = text[tailStart...]
        let (lines, starts) = MarkdownParser.splitLinesWithOffsets(tail)
        var parser = LineParser(lines: lines)
        let parsed = parser.parseWithBounds()
        let lastLineIndex = lines.count - 1

        var commitCount = 0
        var nextLine = 0
        for item in parsed {
            if item.maxInspectedLine < lastLineIndex {
                committedBlocks.append(item.block)
                commitCount += 1
                nextLine = item.nextLineIndex
            } else {
                break
            }
        }

        if commitCount > 0 {
            let advanceBytes = nextLine < starts.count ? starts[nextLine] : tail.utf8.count
            let sliceEnd = utf8.index(tailStart, offsetBy: advanceBytes)
            committedBytes.append(contentsOf: text.utf8[tailStart..<sliceEnd])
        }

        if commitCount == parsed.count {
            return committedBlocks
        }
        var result = committedBlocks
        result.reserveCapacity(committedBlocks.count + (parsed.count - commitCount))
        for i in commitCount..<parsed.count {
            result.append(parsed[i].block)
        }
        return result
    }
}

public enum MarkdownFrontMatter {
    public static func split(_ text: String) -> (fields: [(key: String, value: String)], body: String) {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard let first = lines.first, Self.isDelimiter(first, opening: true),
              let closing = lines.indices.dropFirst().first(where: { Self.isDelimiter(lines[$0], opening: false) }),
              let fields = Self.fields(lines[1..<closing]) else { return ([], text) }
        let body = lines[(closing + 1)...].drop { $0.trimmingCharacters(in: .whitespaces).isEmpty }
        return (fields, body.joined(separator: "\n"))
    }

    private static func isDelimiter(_ line: String, opening: Bool) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\u{FEFF}", with: "")
        return trimmed == "---" || (!opening && trimmed == "...")
    }

    private static func fields(_ lines: ArraySlice<String>) -> [(key: String, value: String)]? {
        var fields: [(key: String, value: String)] = []
        var items: [String] = []
        func finishList() {
            guard !items.isEmpty, !fields.isEmpty else { return }
            fields[fields.count - 1].value = items.joined(separator: ", ")
            items = []
        }
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if let item = trimmed.wholeMatch(of: /-(?:[ \t]+(.*))?/) {
                guard let last = fields.last, last.value.isEmpty || !items.isEmpty else { return nil }
                items.append(unquoted(item.1.map(String.init) ?? ""))
            } else if let pair = trimmed.wholeMatch(of: /([A-Za-z0-9_][A-Za-z0-9_ .-]*?)[ \t]*:(?:[ \t]+(.*))?[ \t]*/) {
                finishList()
                fields.append((String(pair.1), scalar(pair.2.map(String.init) ?? "")))
            } else {
                return nil
            }
        }
        finishList()
        return fields.isEmpty ? nil : fields
    }

    private static func scalar(_ raw: String) -> String {
        let value = raw.trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("["), value.hasSuffix("]") {
            return value.dropFirst().dropLast().split(separator: ",")
                .map { unquoted($0.trimmingCharacters(in: .whitespaces)) }
                .filter { !$0.isEmpty }
                .joined(separator: ", ")
        }
        return unquoted(value)
    }

    private static func unquoted(_ raw: String) -> String {
        let value = raw.trimmingCharacters(in: .whitespaces)
        guard value.count >= 2, let quote = value.first, quote == "\"" || quote == "'", value.last == quote else { return value }
        return String(value.dropFirst().dropLast())
    }
}

private struct Fence {
    let marker: Character
    let length: Int
    let language: String?

    init?(_ line: String) {
        let trimmed = line.drop { $0 == " " || $0 == "\t" }
        guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
        let run = trimmed.prefix { $0 == first }
        guard run.count >= 3 else { return nil }
        let info = trimmed.dropFirst(run.count).trimmingCharacters(in: .whitespaces)
        if first == "`", info.contains("`") { return nil }
        marker = first
        length = run.count
        language = info.split(separator: " ").first.map(String.init).flatMap { $0.isEmpty ? nil : $0 }
    }

    func closes(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.count >= length && trimmed.allSatisfy { $0 == marker }
    }
}

private struct ListMarker {
    let indent: Int
    let number: Int?
    let text: String

    init?(_ line: String) {
        let utf8 = line.utf8
        let end = utf8.endIndex
        var i = utf8.startIndex
        var indentWidth = 0
        while i < end {
            let b = utf8[i]
            if b == 0x20 { indentWidth += 1; i = utf8.index(after: i) }
            else if b == 0x09 { indentWidth += 4; i = utf8.index(after: i) }
            else { break }
        }
        guard i < end else { return nil }
        let b = utf8[i]
        let parsedNumber: Int?
        let isSingleBullet: Bool
        if b == 0x2D || b == 0x2A || b == 0x2B { // '-', '*', '+'
            i = utf8.index(after: i)
            parsedNumber = nil
            isSingleBullet = true
        } else if b >= 0x30 && b <= 0x39 {
            var num = 0
            var digits = 0
            while i < end, utf8[i] >= 0x30 && utf8[i] <= 0x39, digits < 9 {
                num = num * 10 + Int(utf8[i] - 0x30)
                digits += 1
                i = utf8.index(after: i)
            }
            guard i < end, utf8[i] == 0x2E || utf8[i] == 0x29 else { return nil } // '.' or ')'
            i = utf8.index(after: i)
            parsedNumber = num
            isSingleBullet = false
        } else {
            return nil
        }

        if i == end {
            if isSingleBullet { return nil }
            indent = indentWidth
            number = parsedNumber
            text = ""
            return
        }
        guard utf8[i] == 0x20 || utf8[i] == 0x09 else { return nil }
        while i < end, utf8[i] == 0x20 || utf8[i] == 0x09 { i = utf8.index(after: i) }
        indent = indentWidth
        number = parsedNumber
        text = String(line[i..<end])
    }
}

private struct ParsedBlock {
    let block: MarkdownBlock
    let nextLineIndex: Int
    let maxInspectedLine: Int
}

private struct LineParser {
    let lines: [String]
    var index = 0

    init(lines: [String]) {
        self.lines = lines
    }

    mutating func parse() -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        while index < lines.count {
            let line = lines[index]
            if Self.isBlank(line) {
                index += 1
            } else if let fence = Fence(line) {
                blocks.append(code(fence).block)
            } else if let heading = Self.heading(line) {
                blocks.append(heading)
                index += 1
            } else if Self.isRule(line) {
                blocks.append(.rule)
                index += 1
            } else if Self.isQuote(line) {
                blocks.append(quote().block)
            } else if ListMarker(line) != nil {
                blocks.append(list().block)
            } else if isTableStart(at: index) {
                blocks.append(table().block)
            } else {
                blocks.append(paragraph().block)
            }
        }
        return blocks
    }

    mutating func parseWithBounds() -> [ParsedBlock] {
        var blocks: [ParsedBlock] = []
        while index < lines.count {
            let line = lines[index]
            if Self.isBlank(line) {
                index += 1
            } else if let fence = Fence(line) {
                blocks.append(code(fence))
            } else if let heading = Self.heading(line) {
                let consumed = index
                index += 1
                blocks.append(ParsedBlock(block: heading, nextLineIndex: index, maxInspectedLine: consumed))
            } else if Self.isRule(line) {
                let consumed = index
                index += 1
                blocks.append(ParsedBlock(block: .rule, nextLineIndex: index, maxInspectedLine: consumed))
            } else if Self.isQuote(line) {
                blocks.append(quote())
            } else if ListMarker(line) != nil {
                blocks.append(list())
            } else if isTableStart(at: index) {
                blocks.append(table())
            } else {
                blocks.append(paragraph())
            }
        }
        return blocks
    }

    private mutating func code(_ fence: Fence) -> ParsedBlock {
        index += 1
        var body: [String] = []
        while index < lines.count {
            if fence.closes(lines[index]) {
                let closedAt = index
                index += 1
                return ParsedBlock(
                    block: .code(language: fence.language, code: body.joined(separator: "\n"), isClosed: true),
                    nextLineIndex: index,
                    maxInspectedLine: closedAt
                )
            }
            body.append(lines[index])
            index += 1
        }
        return ParsedBlock(
            block: .code(language: fence.language, code: body.joined(separator: "\n"), isClosed: false),
            nextLineIndex: index,
            maxInspectedLine: max(0, lines.count - 1)
        )
    }

    private mutating func quote() -> ParsedBlock {
        var body: [String] = []
        while index < lines.count, Self.isQuote(lines[index]) {
            var line = lines[index].drop { $0 == " " }.dropFirst()
            if line.first == " " { line = line.dropFirst() }
            body.append(String(line))
            index += 1
        }
        var nested = LineParser(lines: body)
        let inspected = min(index, max(0, lines.count - 1))
        return ParsedBlock(block: .quote(nested.parse()), nextLineIndex: index, maxInspectedLine: inspected)
    }

    private mutating func list() -> ParsedBlock {
        var items: [MarkdownListItem] = []
        var indents: [Int] = []
        let ordered = ListMarker(lines[index])?.number != nil
        var maxInspected = index
        while index < lines.count {
            let line = lines[index]
            maxInspected = max(maxInspected, index)
            if let marker = ListMarker(line), !Self.isRule(line) {
                if !items.isEmpty, marker.indent <= (indents.first ?? 0), (marker.number != nil) != ordered { break }
                while let last = indents.last, last > marker.indent { indents.removeLast() }
                if indents.last.map({ $0 < marker.indent }) ?? true { indents.append(marker.indent) }
                let (text, checked) = Self.parseTaskBox(marker.text)
                items.append(MarkdownListItem(text: text, depth: indents.count - 1, number: marker.number, isChecked: checked))
                index += 1
            } else if Self.isBlank(line) {
                var lookahead = index + 1
                while lookahead < lines.count, Self.isBlank(lines[lookahead]) { lookahead += 1 }
                if lookahead >= lines.count {
                    maxInspected = max(0, lines.count - 1)
                    break
                }
                maxInspected = max(maxInspected, lookahead)
                let next = lines[lookahead]
                guard ListMarker(next) != nil || next.first == " " || next.first == "\t" else { break }
                index += 1
            } else if !items.isEmpty, line.first == " " || line.first == "\t", Fence(line) == nil {
                items[items.count - 1].text += "\n" + line.trimmingCharacters(in: .whitespaces)
                index += 1
            } else {
                break
            }
        }
        if index >= lines.count { maxInspected = max(0, lines.count - 1) }
        return ParsedBlock(block: .list(ordered: ordered, items: items), nextLineIndex: index, maxInspectedLine: maxInspected)
    }

    private func isTableStart(at position: Int) -> Bool {
        guard position + 1 < lines.count, lines[position].contains("|") else { return false }
        guard let alignments = MarkdownParser.alignments(lines[position + 1]) else { return false }
        return lines[position + 1].contains("|") || alignments.count > 1
    }

    private mutating func table() -> ParsedBlock {
        let header = MarkdownParser.cells(lines[index])
        let alignments = MarkdownParser.alignments(lines[index + 1]) ?? []
        index += 2
        var rows: [[String]] = []
        while index < lines.count, lines[index].contains("|"), !Self.isBlank(lines[index]) {
            var row = MarkdownParser.cells(lines[index])
            if row.count < header.count { row += Array(repeating: "", count: header.count - row.count) }
            rows.append(Array(row.prefix(header.count)))
            index += 1
        }
        let paddedAlignments = Array((alignments + Array(repeating: .leading, count: max(0, header.count - alignments.count))).prefix(header.count))
        let inspected = min(index, max(0, lines.count - 1))
        return ParsedBlock(block: .table(header: header, alignments: paddedAlignments, rows: rows), nextLineIndex: index, maxInspectedLine: inspected)
    }

    private mutating func paragraph() -> ParsedBlock {
        var body: [String] = []
        var maxInspected = index
        while index < lines.count {
            let line = lines[index]
            maxInspected = max(maxInspected, index)
            if Self.isBlank(line) { break }
            if !body.isEmpty {
                if Self.startsBlock(line) { break }
                if index + 1 < lines.count {
                    if line.contains("|") {
                        maxInspected = max(maxInspected, index + 1)
                        if isTableStart(at: index) { break }
                    }
                } else if line.contains("|") {
                    // Could become a table header once the next line arrives.
                    maxInspected = max(0, lines.count - 1)
                }
            }
            body.append(line)
            index += 1
        }
        if index >= lines.count { maxInspected = max(0, lines.count - 1) }
        return ParsedBlock(block: .paragraph(body.joined(separator: "\n")), nextLineIndex: index, maxInspectedLine: maxInspected)
    }

    private static func startsBlock(_ line: String) -> Bool {
        Fence(line) != nil || heading(line) != nil || isRule(line) || isQuote(line) || ListMarker(line) != nil
    }

    private static func parseTaskBox(_ text: String) -> (String, Bool?) {
        let utf8 = text.utf8
        guard utf8.count >= 4 else { return (text, nil) }
        let i0 = utf8.startIndex
        guard utf8[i0] == 0x5B else { return (text, nil) } // '['
        let i1 = utf8.index(after: i0)
        let mark = utf8[i1]
        guard mark == 0x20 || mark == 0x78 || mark == 0x58 else { return (text, nil) } // ' ', 'x', 'X'
        let i2 = utf8.index(after: i1)
        guard utf8[i2] == 0x5D else { return (text, nil) } // ']'
        var i3 = utf8.index(after: i2)
        guard i3 < utf8.endIndex, utf8[i3] == 0x20 || utf8[i3] == 0x09 else { return (text, nil) }
        while i3 < utf8.endIndex, utf8[i3] == 0x20 || utf8[i3] == 0x09 { i3 = utf8.index(after: i3) }
        return (String(text[i3...]), mark != 0x20)
    }

    private static func heading(_ line: String) -> MarkdownBlock? {
        let utf8 = line.utf8
        let end = utf8.endIndex
        var i = utf8.startIndex
        var spaces = 0
        while i < end, utf8[i] == 0x20, spaces < 3 {
            spaces += 1
            i = utf8.index(after: i)
        }
        guard i < end, utf8[i] == 0x23 else { return nil } // '#'
        var level = 0
        while i < end, utf8[i] == 0x23, level < 6 {
            level += 1
            i = utf8.index(after: i)
        }
        guard level >= 1 else { return nil }
        if i == end {
            return .heading(level: level, text: "")
        }
        guard utf8[i] == 0x20 || utf8[i] == 0x09 else { return nil }
        while i < end, utf8[i] == 0x20 || utf8[i] == 0x09 { i = utf8.index(after: i) }
        var textEnd = end
        while textEnd > i {
            let prev = utf8.index(before: textEnd)
            if utf8[prev] == 0x20 || utf8[prev] == 0x09 { textEnd = prev } else { break }
        }
        // Strip optional closing ` +###`
        var hashEnd = textEnd
        while hashEnd > i, utf8[utf8.index(before: hashEnd)] == 0x23 {
            hashEnd = utf8.index(before: hashEnd)
        }
        if hashEnd < textEnd && hashEnd > i {
            let beforeHashes = utf8[utf8.index(before: hashEnd)]
            if beforeHashes == 0x20 || beforeHashes == 0x09 {
                var wsStart = hashEnd
                while wsStart > i {
                    let prev = utf8.index(before: wsStart)
                    if utf8[prev] == 0x20 || utf8[prev] == 0x09 { wsStart = prev } else { break }
                }
                textEnd = wsStart
            }
        }
        return .heading(level: level, text: String(line[i..<textEnd]))
    }

    @inline(__always)
    private static func isBlank(_ line: String) -> Bool {
        for b in line.utf8 {
            if b >= 0x80 { return line.trimmingCharacters(in: .whitespaces).isEmpty }
            if b != 0x20 && b != 0x09 { return false }
        }
        return true
    }

    private static func isRule(_ line: String) -> Bool {
        var marker: UInt8 = 0
        var count = 0
        for b in line.utf8 {
            if b == 0x20 || b == 0x09 { continue }
            if marker == 0 {
                guard b == 0x2D || b == 0x2A || b == 0x5F else { return false }
                marker = b
            } else if b != marker {
                return false
            }
            count += 1
        }
        return count >= 3
    }

    private static func isQuote(_ line: String) -> Bool {
        let utf8 = line.utf8
        var i = utf8.startIndex
        while i < utf8.endIndex, utf8[i] == 0x20 { i = utf8.index(after: i) }
        return i < utf8.endIndex && utf8[i] == 0x3E // '>'
    }
}
