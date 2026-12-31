import Foundation

public enum CodeLanguage: String, Sendable, Hashable, CaseIterable {
    case python
    case typescript
    case javascript
    case swift
    case go
    case rust
    case ruby
    case shell
    case markdown
    case toml
    case yaml
    case json
    case html
    case css
    case plain

    public init(path: String) {
        let name = (path as NSString).lastPathComponent.lowercased()
        let ext = (name as NSString).pathExtension
        switch ext {
        case "py", "pyi": self = .python
        case "ts", "tsx", "mts", "cts": self = .typescript
        case "js", "jsx", "mjs", "cjs": self = .javascript
        case "swift": self = .swift
        case "go": self = .go
        case "rs": self = .rust
        case "rb", "rake": self = .ruby
        case "sh", "bash", "zsh": self = .shell
        case "md", "markdown": self = .markdown
        case "toml": self = .toml
        case "yml", "yaml": self = .yaml
        case "json": self = .json
        case "html", "htm": self = .html
        case "css", "scss": self = .css
        default: self = ["makefile", "dockerfile", "gemfile"].contains(name) ? .shell : .plain
        }
    }

    public var title: String {
        switch self {
        case .python: "Python"
        case .typescript: "TypeScript"
        case .javascript: "JavaScript"
        case .swift: "Swift"
        case .go: "Go"
        case .rust: "Rust"
        case .ruby: "Ruby"
        case .shell: "Shell"
        case .markdown: "Markdown"
        case .toml: "TOML"
        case .yaml: "YAML"
        case .json: "JSON"
        case .html: "HTML"
        case .css: "CSS"
        case .plain: "Plain text"
        }
    }

    var lineComment: String? {
        switch self {
        case .python, .ruby, .shell, .toml, .yaml: "#"
        case .typescript, .javascript, .swift, .go, .rust, .css: "//"
        case .markdown, .json, .html, .plain: nil
        }
    }

    private static let pythonKeywords: Set<String> = [
        "def", "class", "return", "import", "from", "with", "if", "not", "raise", "for", "in", "as", "is",
        "None", "True", "False", "self", "and", "or", "elif", "else", "try", "except", "finally", "pass",
        "lambda", "await", "async", "yield", "while", "break", "continue", "global", "assert", "del",
    ]
    private static let jsKeywords: Set<String> = [
        "import", "from", "export", "default", "function", "return", "const", "let", "var", "if", "else",
        "for", "while", "of", "in", "new", "class", "extends", "type", "interface", "async", "await", "try",
        "catch", "finally", "throw", "null", "undefined", "true", "false", "this", "typeof", "switch", "case",
        "break", "continue", "enum", "as", "implements",
    ]
    private static let swiftKeywords: Set<String> = [
        "import", "func", "let", "var", "if", "else", "guard", "return", "struct", "class", "enum", "protocol",
        "extension", "case", "switch", "for", "in", "while", "try", "throw", "throws", "async", "await",
        "public", "private", "fileprivate", "internal", "static", "self", "Self", "nil", "true", "false",
        "init", "some", "any", "where", "defer", "do", "catch", "mutating", "final", "override", "typealias",
        "actor", "nonisolated",
    ]
    private static let goKeywords: Set<String> = [
        "package", "import", "func", "return", "var", "const", "type", "struct", "interface", "if", "else",
        "for", "range", "switch", "case", "go", "defer", "chan", "map", "nil", "true", "false", "break",
        "continue", "select",
    ]
    private static let rustKeywords: Set<String> = [
        "fn", "let", "mut", "pub", "struct", "enum", "impl", "trait", "use", "mod", "return", "if", "else",
        "match", "for", "in", "while", "loop", "self", "Self", "true", "false", "async", "await", "move",
        "where", "crate", "const", "static", "type",
    ]
    private static let rubyKeywords: Set<String> = [
        "def", "class", "module", "end", "if", "else", "elsif", "unless", "return", "do", "while", "nil",
        "true", "false", "self", "require", "yield", "begin", "rescue", "ensure", "attr_reader", "attr_accessor",
    ]
    private static let shellKeywords: Set<String> = [
        "if", "then", "else", "fi", "for", "do", "done", "while", "case", "esac", "function", "return",
        "export", "local", "in",
    ]
    private static let dataKeywords: Set<String> = ["true", "false", "null"]
    private static let emptyKeywords: Set<String> = []
    static let definitionKeywordSet: Set<String> = ["def", "function", "func", "fn"]
    static let typeKeywordSet: Set<String> = [
        "class", "type", "struct", "enum", "protocol", "interface", "trait", "extension", "impl", "module", "actor",
    ]

    var keywords: Set<String> {
        switch self {
        case .python: Self.pythonKeywords
        case .typescript, .javascript: Self.jsKeywords
        case .swift: Self.swiftKeywords
        case .go: Self.goKeywords
        case .rust: Self.rustKeywords
        case .ruby: Self.rubyKeywords
        case .shell: Self.shellKeywords
        case .yaml, .json: Self.dataKeywords
        case .markdown, .toml, .html, .css, .plain: Self.emptyKeywords
        }
    }

    var definitionKeywords: Set<String> { Self.definitionKeywordSet }

    var typeKeywords: Set<String> { Self.typeKeywordSet }
}

public struct CodeToken: Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        case plain
        case keyword
        case string
        case comment
        case number
        case function
        case type
        case decorator
        case heading
        case punctuation
    }

    public var text: String
    public var kind: Kind

    public init(_ text: String, _ kind: Kind) {
        self.text = text
        self.kind = kind
    }
}

public enum CodeTokenizer {
    public static func tokens(_ line: String, language: CodeLanguage) -> [CodeToken] {
        switch language {
        case .markdown: return markdown(line)
        case .toml: return toml(line)
        case .plain: return line.isEmpty ? [] : [CodeToken(line, .plain)]
        default: return code(line, language: language)
        }
    }

    private static func markdown(_ line: String) -> [CodeToken] {
        guard !line.isEmpty else { return [] }
        let utf8 = line.utf8
        if utf8[utf8.startIndex] == 0x23 { return [CodeToken(line, .heading)] }
        var i = skipWhitespace(in: line, from: utf8.startIndex)
        guard i < utf8.endIndex else { return [CodeToken(line, .plain)] }
        let b = utf8[i]
        if b == 0x2D || b == 0x2A { // '-' or '*'
            i = utf8.index(after: i)
        } else if isAsciiDigit(b) {
            while i < utf8.endIndex, isAsciiDigit(utf8[i]) { i = utf8.index(after: i) }
            guard i < utf8.endIndex, utf8[i] == 0x2E else { return [CodeToken(line, .plain)] }
            i = utf8.index(after: i)
        } else {
            return [CodeToken(line, .plain)]
        }
        guard i < utf8.endIndex, isWhitespaceAt(line, i) else { return [CodeToken(line, .plain)] }
        let afterMarker = advanceChar(in: line, from: i)
        return [CodeToken(String(line[..<afterMarker]), .keyword), CodeToken(String(line[afterMarker...]), .plain)]
    }

    private static func toml(_ line: String) -> [CodeToken] {
        guard !line.isEmpty else { return [] }
        let utf8 = line.utf8
        let end = utf8.endIndex
        let trimStart = skipHorizontalWhitespace(in: line, from: utf8.startIndex)
        if trimStart < end {
            let first = utf8[trimStart]
            if first == 0x23 { return [CodeToken(line, .comment)] }
            if first == 0x5B { return [CodeToken(line, .type)] }
        }
        var keyEnd = skipWhitespace(in: line, from: utf8.startIndex)
        let keyBegin = keyEnd
        while keyEnd < end {
            let b = utf8[keyEnd]
            if b < 0x80 {
                if isAsciiWord(b) || b == 0x2E || b == 0x2D {
                    keyEnd = utf8.index(after: keyEnd)
                } else {
                    break
                }
            } else {
                let scalar = line.unicodeScalars[keyEnd]
                if isUnicodeWord(scalar) {
                    keyEnd = line.unicodeScalars.index(after: keyEnd)
                } else {
                    break
                }
            }
        }
        if keyEnd > keyBegin {
            let eqPos = skipWhitespace(in: line, from: keyEnd)
            if eqPos < end, utf8[eqPos] == 0x3D {
                let valStart = skipWhitespace(in: line, from: utf8.index(after: eqPos))
                let value = String(line[valStart...])
                let kind: CodeToken.Kind = (valStart < end && (utf8[valStart] == 0x22 || utf8[valStart] == 0x27)) ? .string : .number
                return [
                    CodeToken(String(line[..<keyEnd]), .function),
                    CodeToken(String(line[keyEnd..<valStart]), .punctuation),
                    CodeToken(value, kind),
                ]
            }
        }
        let isQuoted = trimStart < end && utf8[trimStart] == 0x22
        return [CodeToken(line, isQuoted ? .string : .plain)]
    }

    private static func code(_ line: String, language: CodeLanguage) -> [CodeToken] {
        guard !line.isEmpty else { return [] }
        let keywords = language.keywords
        let defKeywords = CodeLanguage.definitionKeywordSet
        let typeKeywords = CodeLanguage.typeKeywordSet
        let hashComment = language.lineComment == "#"
        let slashComment = language.lineComment == "//"
        let hasBlockComment = language != .python && language != .ruby && language != .shell

        let utf8 = line.utf8
        let end = utf8.endIndex
        var tokens: [CodeToken] = []
        tokens.reserveCapacity(min(line.utf8.count / 3 + 2, 64))
        var previousWord = ""
        var index = utf8.startIndex

        var runStart: String.UTF8View.Index?
        var runKind: CodeToken.Kind = .plain

        @inline(__always)
        func flushRun(to position: String.UTF8View.Index) {
            if let start = runStart {
                tokens.append(CodeToken(String(line[start..<position]), runKind))
                runStart = nil
            }
        }

        @inline(__always)
        func appendRun(_ kind: CodeToken.Kind, from start: String.UTF8View.Index) {
            if runStart != nil {
                if runKind != kind {
                    flushRun(to: start)
                    runStart = start
                    runKind = kind
                }
            } else {
                runStart = start
                runKind = kind
            }
        }

        while index < end {
            let b = utf8[index]

            if hashComment && b == 0x23 {
                flushRun(to: index)
                tokens.append(CodeToken(String(line[index..<end]), .comment))
                index = end
                break
            }

            if b == 0x2F { // '/'
                let next = utf8.index(after: index)
                if next < end {
                    let nb = utf8[next]
                    if slashComment && nb == 0x2F {
                        flushRun(to: index)
                        tokens.append(CodeToken(String(line[index..<end]), .comment))
                        index = end
                        break
                    }
                    if hasBlockComment && nb == 0x2A {
                        flushRun(to: index)
                        var scan = utf8.index(after: next)
                        var commentEnd = end
                        while scan < end {
                            if utf8[scan] == 0x2A {
                                let afterStar = utf8.index(after: scan)
                                if afterStar < end, utf8[afterStar] == 0x2F {
                                    commentEnd = utf8.index(after: afterStar)
                                    break
                                }
                            }
                            scan = utf8.index(after: scan)
                        }
                        tokens.append(CodeToken(String(line[index..<commentEnd]), .comment))
                        index = commentEnd
                        continue
                    }
                }
            }

            if b == 0x22 || b == 0x27 || b == 0x60 { // '"', '\'', '`'
                flushRun(to: index)
                var scan = utf8.index(after: index)
                while scan < end {
                    let sb = utf8[scan]
                    if sb == b {
                        scan = utf8.index(after: scan)
                        break
                    }
                    if sb == 0x5C { // '\\'
                        scan = utf8.index(after: scan)
                        if scan < end { scan = advanceChar(in: line, from: scan) }
                    } else {
                        scan = advanceChar(in: line, from: scan)
                    }
                }
                tokens.append(CodeToken(String(line[index..<scan]), .string))
                index = scan
                previousWord = ""
                continue
            }

            if b == 0x40 { // '@'
                var scan = utf8.index(after: index)
                let afterAt = scan
                while scan < end {
                    let sb = utf8[scan]
                    if sb < 0x80 {
                        if isAsciiWord(sb) || sb == 0x2E {
                            scan = utf8.index(after: scan)
                        } else {
                            break
                        }
                    } else {
                        let scalar = line.unicodeScalars[scan]
                        if isUnicodeWord(scalar) {
                            scan = line.unicodeScalars.index(after: scan)
                        } else {
                            break
                        }
                    }
                }
                if scan > afterAt {
                    flushRun(to: index)
                    tokens.append(CodeToken(String(line[index..<scan]), .decorator))
                    index = scan
                    continue
                }
            }

            if isAsciiDigit(b), isSingleByteCharacter(in: line, at: index) {
                flushRun(to: index)
                var scan = utf8.index(after: index)
                while scan < end, isAsciiDigit(utf8[scan]), isSingleByteCharacter(in: line, at: scan) { scan = utf8.index(after: scan) }
                if scan < end, utf8[scan] == 0x2E {
                    let afterDot = utf8.index(after: scan)
                    if afterDot < end, isAsciiDigit(utf8[afterDot]), isSingleByteCharacter(in: line, at: afterDot) {
                        scan = utf8.index(after: afterDot)
                        while scan < end, isAsciiDigit(utf8[scan]), isSingleByteCharacter(in: line, at: scan) { scan = utf8.index(after: scan) }
                    }
                }
                tokens.append(CodeToken(String(line[index..<scan]), .number))
                index = scan
                previousWord = ""
                continue
            }

            if isAsciiIdentStart(b) {
                var scan = utf8.index(after: index)
                while scan < end {
                    let sb = utf8[scan]
                    if sb < 0x80 {
                        if isAsciiIdentCont(sb) {
                            scan = utf8.index(after: scan)
                        } else {
                            break
                        }
                    } else {
                        let scalar = line.unicodeScalars[scan]
                        if isUnicodeWord(scalar) {
                            scan = line.unicodeScalars.index(after: scan)
                        } else {
                            break
                        }
                    }
                }
                let word = String(line[index..<scan])
                let kind: CodeToken.Kind
                if keywords.contains(word) {
                    kind = .keyword
                } else if !previousWord.isEmpty && defKeywords.contains(previousWord) {
                    kind = .function
                } else if (!previousWord.isEmpty && typeKeywords.contains(previousWord)) || (b >= 0x41 && b <= 0x5A) {
                    kind = .type
                } else {
                    kind = .plain
                }
                if kind == .plain {
                    appendRun(.plain, from: index)
                } else {
                    flushRun(to: index)
                    tokens.append(CodeToken(word, kind))
                }
                index = scan
                previousWord = word
                continue
            }

            if b < 0x80 {
                if isSingleByteCharacter(in: line, at: index) {
                    let isWS = isAsciiWhitespace(b)
                    appendRun(isWS ? .plain : .punctuation, from: index)
                    if !isWS { previousWord = "" }
                    index = utf8.index(after: index)
                } else {
                    let isWS = line[index].isWhitespace
                    appendRun(isWS ? .plain : .punctuation, from: index)
                    if !isWS { previousWord = "" }
                    index = line.index(after: index)
                }
            } else {
                let scalar = line.unicodeScalars[index]
                if scalar.properties.generalCategory == .decimalNumber {
                    flushRun(to: index)
                    var scan = line.unicodeScalars.index(after: index)
                    while scan < end, isDecimalDigit(in: line, at: scan) {
                        scan = line.unicodeScalars.index(after: scan)
                    }
                    if scan < end, utf8[scan] == 0x2E {
                        let afterDot = utf8.index(after: scan)
                        if afterDot < end, isDecimalDigit(in: line, at: afterDot) {
                            scan = line.unicodeScalars.index(after: afterDot)
                            while scan < end, isDecimalDigit(in: line, at: scan) {
                                scan = line.unicodeScalars.index(after: scan)
                            }
                        }
                    }
                    tokens.append(CodeToken(String(line[index..<scan]), .number))
                    index = scan
                    previousWord = ""
                } else {
                    let isWS = line[index].isWhitespace
                    appendRun(isWS ? .plain : .punctuation, from: index)
                    if !isWS { previousWord = "" }
                    index = line.index(after: index)
                }
            }
        }
        flushRun(to: end)
        return tokens
    }

    @inline(__always)
    private static func isAsciiLetter(_ b: UInt8) -> Bool {
        (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A)
    }

    @inline(__always)
    private static func isAsciiDigit(_ b: UInt8) -> Bool {
        b >= 0x30 && b <= 0x39
    }

    @inline(__always)
    private static func isAsciiWord(_ b: UInt8) -> Bool {
        isAsciiLetter(b) || isAsciiDigit(b) || b == 0x5F
    }

    @inline(__always)
    private static func isAsciiIdentStart(_ b: UInt8) -> Bool {
        isAsciiLetter(b) || b == 0x5F || b == 0x24
    }

    @inline(__always)
    private static func isAsciiIdentCont(_ b: UInt8) -> Bool {
        isAsciiWord(b) || b == 0x24
    }

    @inline(__always)
    private static func isAsciiWhitespace(_ b: UInt8) -> Bool {
        b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D || b == 0x0B || b == 0x0C
    }

    private static func isUnicodeWord(_ scalar: Unicode.Scalar) -> Bool {
        let props = scalar.properties
        if props.isAlphabetic { return true }
        let cat = props.generalCategory
        return cat == .decimalNumber || cat == .connectorPunctuation || cat == .nonspacingMark
            || cat == .spacingMark || cat == .enclosingMark
    }

    private static func isDecimalDigit(in line: String, at index: String.UTF8View.Index) -> Bool {
        let b = line.utf8[index]
        if b < 0x80 { return isAsciiDigit(b) }
        return line.unicodeScalars[index].properties.generalCategory == .decimalNumber
    }

    @inline(__always)
    private static func isWhitespaceAt(_ line: String, _ index: String.UTF8View.Index) -> Bool {
        let b = line.utf8[index]
        return b < 0x80 ? isAsciiWhitespace(b) : line[index].isWhitespace
    }

    @inline(__always)
    private static func advanceChar(in line: String, from index: String.UTF8View.Index) -> String.UTF8View.Index {
        let b = line.utf8[index]
        if b < 0x80 {
            let next = line.utf8.index(after: index)
            if b == 0x0D, next < line.utf8.endIndex, line.utf8[next] == 0x0A {
                return line.utf8.index(after: next)
            }
            return next
        }
        return line.index(after: index)
    }

    private static func skipWhitespace(in line: String, from start: String.UTF8View.Index) -> String.UTF8View.Index {
        let utf8 = line.utf8
        let end = utf8.endIndex
        var i = start
        while i < end {
            let b = utf8[i]
            if b < 0x80 {
                guard isAsciiWhitespace(b) else { break }
                i = utf8.index(after: i)
            } else {
                guard line[i].isWhitespace else { break }
                i = line.index(after: i)
            }
        }
        return i
    }

    @inline(__always)
    private static func isSingleByteCharacter(in line: String, at index: String.UTF8View.Index) -> Bool {
        let next = line.utf8.index(after: index)
        if next == line.utf8.endIndex { return true }
        let nb = line.utf8[next]
        if nb < 0x80 {
            return !(line.utf8[index] == 0x0D && nb == 0x0A)
        }
        return line.index(after: index) == next
    }

    private static func skipHorizontalWhitespace(in line: String, from start: String.UTF8View.Index) -> String.UTF8View.Index {
        let utf8 = line.utf8
        let end = utf8.endIndex
        var i = start
        while i < end {
            let b = utf8[i]
            if b < 0x80 {
                guard b == 0x20 || b == 0x09 else { break }
                i = utf8.index(after: i)
            } else {
                let scalar = line.unicodeScalars[i]
                guard scalar.properties.generalCategory == .spaceSeparator else { break }
                i = line.unicodeScalars.index(after: i)
            }
        }
        return i
    }
}

public struct CodeSymbol: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable, Hashable {
        case type
        case function
        case heading
        case section
    }

    public var name: String
    public var line: Int
    public var kind: Kind
    public var depth: Int

    public var id: Int { line }

    public init(name: String, line: Int, kind: Kind, depth: Int) {
        self.name = name
        self.line = line
        self.kind = kind
        self.depth = depth
    }
}

public enum CodeOutline {
    private static let swiftModifiers: Set<Substring> = [
        "public", "private", "fileprivate", "internal", "open",
        "static", "final", "override", "mutating", "nonisolated",
    ]
    private static let swiftDecls: Set<Substring> = [
        "struct", "class", "enum", "protocol", "extension", "actor", "func",
    ]

    public static func symbols(_ lines: [String], language: CodeLanguage) -> [CodeSymbol] {
        var result: [CodeSymbol] = []
        for (offset, line) in lines.enumerated() {
            if let sym = symbol(line, number: offset + 1, language: language) {
                result.append(sym)
            }
        }
        return result
    }

    static func symbol(_ line: String, number: Int, language: CodeLanguage) -> CodeSymbol? {
        guard !line.isEmpty else { return nil }
        let utf8 = line.utf8
        let end = utf8.endIndex
        let firstByte = utf8[utf8.startIndex]
        let depth = (firstByte == 0x20 || firstByte == 0x09) ? 1 : 0

        switch language {
        case .python:
            return pythonSymbol(line, number: number, depth: depth)
        case .typescript, .javascript:
            return jsSymbol(line, number: number, depth: depth)
        case .swift:
            return swiftSymbol(line, number: number, depth: depth)
        case .go:
            return goSymbol(line, number: number)
        case .rust:
            return rustSymbol(line, number: number, depth: depth)
        case .ruby:
            return rubySymbol(line, number: number, depth: depth)
        case .markdown:
            guard firstByte == 0x23 else { return nil }
            var i = utf8.startIndex
            var count = 0
            while i < end, utf8[i] == 0x23 {
                count += 1
                i = utf8.index(after: i)
            }
            let afterSpace = skipWS(line, from: i)
            guard afterSpace > i else { return nil }
            return CodeSymbol(name: String(line[afterSpace...]), line: number, kind: .heading, depth: count - 1)
        case .toml:
            guard firstByte == 0x5B else { return nil }
            var i = utf8.startIndex
            while i < end, utf8[i] == 0x5B { i = utf8.index(after: i) }
            let nameStart = i
            while i < end, utf8[i] != 0x5D { i = utf8.index(after: i) }
            guard i > nameStart, i < end, utf8[i] == 0x5D else { return nil }
            return CodeSymbol(name: String(line[nameStart..<i]), line: number, kind: .section, depth: 0)
        default:
            return nil
        }
    }

    private static func pythonSymbol(_ line: String, number: Int, depth: Int) -> CodeSymbol? {
        var i = skipWS(line, from: line.utf8.startIndex)
        guard let (first, afterFirst) = readToken(line, from: i) else { return nil }
        var keyword = first
        i = afterFirst
        if keyword == "async" {
            let nextStart = skipWS(line, from: i)
            guard nextStart > i, let (second, afterSecond) = readToken(line, from: nextStart) else { return nil }
            keyword = second
            i = afterSecond
        }
        guard keyword == "class" || keyword == "def" else { return nil }
        let nameStart = skipWS(line, from: i)
        guard nameStart > i, let (name, _) = readWord(line, from: nameStart) else { return nil }
        return CodeSymbol(name: String(name), line: number, kind: keyword == "class" ? .type : .function, depth: depth)
    }

    private static func jsSymbol(_ line: String, number: Int, depth: Int) -> CodeSymbol? {
        var i = skipWS(line, from: line.utf8.startIndex)
        guard let (w0, a0) = readToken(line, from: i) else { return nil }
        var word = w0
        i = a0
        var sawDefaultOrAsync = false
        if word == "export" {
            let n = skipWS(line, from: i)
            guard n > i, let (w, a) = readToken(line, from: n) else { return nil }
            word = w; i = a
        }
        if word == "default" {
            sawDefaultOrAsync = true
            let n = skipWS(line, from: i)
            guard n > i, let (w, a) = readToken(line, from: n) else { return nil }
            word = w; i = a
        }
        if word == "async" {
            sawDefaultOrAsync = true
            let n = skipWS(line, from: i)
            guard n > i, let (w, a) = readToken(line, from: n) else { return nil }
            word = w; i = a
        }
        if word == "function" || word == "class" || word == "type" || word == "interface" {
            let nameStart = skipWS(line, from: i)
            guard nameStart > i, let (name, _) = readWord(line, from: nameStart) else { return nil }
            return CodeSymbol(name: String(name), line: number, kind: word == "function" ? .function : .type, depth: depth)
        }
        if !sawDefaultOrAsync, word == "const" {
            let nameStart = skipWS(line, from: i)
            guard nameStart > i, let (name, afterName) = readWord(line, from: nameStart) else { return nil }
            let eqPos = skipWS(line, from: afterName)
            guard eqPos < line.utf8.endIndex, line.utf8[eqPos] == 0x3D else { return nil }
            var rhs = skipWS(line, from: line.utf8.index(after: eqPos))
            if let (maybeAsync, afterAsync) = readWord(line, from: rhs), maybeAsync == "async" {
                rhs = skipWS(line, from: afterAsync)
            }
            guard rhs < line.utf8.endIndex, line.utf8[rhs] == 0x28 else { return nil } // '('
            return CodeSymbol(name: String(name), line: number, kind: .function, depth: depth)
        }
        return nil
    }

    private static func swiftSymbol(_ line: String, number: Int, depth: Int) -> CodeSymbol? {
        let utf8 = line.utf8
        let end = utf8.endIndex
        var i = skipWS(line, from: utf8.startIndex)
        while i < end {
            if utf8[i] == 0x40 { // '@\w+'
                let afterAt = utf8.index(after: i)
                guard let (_, wordEnd) = readWord(line, from: afterAt) else { return nil }
                let next = skipWS(line, from: wordEnd)
                guard next > wordEnd else { return nil }
                i = next
                continue
            }
            guard let (word, wordEnd) = readWord(line, from: i) else { return nil }
            if swiftModifiers.contains(word) {
                let next = skipWS(line, from: wordEnd)
                guard next > wordEnd else { return nil }
                i = next
                continue
            }
            guard swiftDecls.contains(word) else { return nil }
            let nameStart = skipWS(line, from: wordEnd)
            guard nameStart > wordEnd, let (name, _) = readWord(line, from: nameStart, allowDot: true) else { return nil }
            return CodeSymbol(name: String(name), line: number, kind: word == "func" ? .function : .type, depth: depth)
        }
        return nil
    }

    private static func goSymbol(_ line: String, number: Int) -> CodeSymbol? {
        let utf8 = line.utf8
        let end = utf8.endIndex
        guard let (word, wordEnd) = readWord(line, from: utf8.startIndex),
              word == "func" || word == "type" else { return nil }
        var i = skipWS(line, from: wordEnd)
        guard i > wordEnd else { return nil }
        if i < end, utf8[i] == 0x28 { // '(' receiver
            i = utf8.index(after: i)
            while i < end, utf8[i] != 0x29 { i = utf8.index(after: i) }
            guard i < end else { return nil }
            i = skipWS(line, from: utf8.index(after: i))
        }
        guard let (name, _) = readWord(line, from: i) else { return nil }
        return CodeSymbol(name: String(name), line: number, kind: word == "func" ? .function : .type, depth: 0)
    }

    private static func rustSymbol(_ line: String, number: Int, depth: Int) -> CodeSymbol? {
        let utf8 = line.utf8
        let end = utf8.endIndex
        let i = skipWS(line, from: utf8.startIndex)
        guard let (first, afterFirst) = readWord(line, from: i) else { return nil }
        var word = first
        var wordEnd = afterFirst
        if word == "pub" {
            if wordEnd < end, utf8[wordEnd] == 0x28 {
                var scan = utf8.index(after: wordEnd)
                while scan < end, utf8[scan] != 0x29 { scan = utf8.index(after: scan) }
                guard scan < end else { return nil }
                wordEnd = utf8.index(after: scan)
            }
            let next = skipWS(line, from: wordEnd)
            guard next > wordEnd, let (w, we) = readWord(line, from: next) else { return nil }
            word = w; wordEnd = we
        }
        if word == "async" {
            let next = skipWS(line, from: wordEnd)
            guard next > wordEnd, let (w, we) = readWord(line, from: next) else { return nil }
            word = w; wordEnd = we
        }
        guard word == "fn" || word == "struct" || word == "enum" || word == "trait" || word == "impl" else { return nil }
        let nameStart = skipWS(line, from: wordEnd)
        guard nameStart > wordEnd, let (name, _) = readWord(line, from: nameStart) else { return nil }
        return CodeSymbol(name: String(name), line: number, kind: word == "fn" ? .function : .type, depth: depth)
    }

    private static func rubySymbol(_ line: String, number: Int, depth: Int) -> CodeSymbol? {
        let i = skipWS(line, from: line.utf8.startIndex)
        guard let (word, wordEnd) = readWord(line, from: i),
              word == "class" || word == "module" || word == "def" else { return nil }
        let nameStart = skipWS(line, from: wordEnd)
        guard nameStart > wordEnd, let (name, _) = readWord(line, from: nameStart, allowDot: true, allowColon: true) else { return nil }
        return CodeSymbol(name: String(name), line: number, kind: word == "def" ? .function : .type, depth: depth)
    }

    @inline(__always)
    private static func isWS(_ b: UInt8) -> Bool {
        b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D || b == 0x0B || b == 0x0C
    }

    @inline(__always)
    private static func isWordByte(_ b: UInt8) -> Bool {
        (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || (b >= 0x30 && b <= 0x39) || b == 0x5F
    }

    private static func skipWS(_ line: String, from start: String.UTF8View.Index) -> String.UTF8View.Index {
        let utf8 = line.utf8
        let end = utf8.endIndex
        var i = start
        while i < end {
            let b = utf8[i]
            if b < 0x80 {
                guard isWS(b) else { break }
                i = utf8.index(after: i)
            } else {
                guard line[i].isWhitespace else { break }
                i = line.index(after: i)
            }
        }
        return i
    }

    private static func readToken(_ line: String, from start: String.UTF8View.Index) -> (Substring, String.UTF8View.Index)? {
        let utf8 = line.utf8
        let end = utf8.endIndex
        var i = start
        while i < end, isWordByte(utf8[i]) { i = utf8.index(after: i) }
        guard i > start else { return nil }
        return (line[start..<i], i)
    }

    private static func readWord(
        _ line: String, from start: String.UTF8View.Index, allowDot: Bool = false, allowColon: Bool = false
    ) -> (Substring, String.UTF8View.Index)? {
        let utf8 = line.utf8
        let end = utf8.endIndex
        var i = start
        while i < end {
            let b = utf8[i]
            if b < 0x80 {
                if isWordByte(b) || (allowDot && b == 0x2E) || (allowColon && b == 0x3A) {
                    i = utf8.index(after: i)
                } else {
                    break
                }
            } else {
                let scalar = line.unicodeScalars[i]
                let props = scalar.properties
                let cat = props.generalCategory
                if props.isAlphabetic || cat == .decimalNumber || cat == .connectorPunctuation
                    || cat == .nonspacingMark || cat == .spacingMark || cat == .enclosingMark {
                    i = line.unicodeScalars.index(after: i)
                } else {
                    break
                }
            }
        }
        guard i > start else { return nil }
        return (line[start..<i], i)
    }
}

public struct FuzzyMatch: Sendable, Hashable {
    public var score: Double
    public var positions: [Int]

    public init(score: Double, positions: [Int]) {
        self.score = score
        self.positions = positions
    }

    public static func match(_ query: String, in candidate: String) -> FuzzyMatch? {
        let needle = Array(query.lowercased().filter { !$0.isWhitespace })
        guard !needle.isEmpty else { return FuzzyMatch(score: 0, positions: []) }
        let characters = Array(candidate)
        let lowered = Array(candidate.lowercased())
        guard lowered.count == characters.count else { return nil }
        let nameStart = (characters.lastIndex(of: "/") ?? -1) + 1
        var positions: [Int] = []
        var score = 0.0
        var last = -2
        var next = 0
        for index in characters.indices where next < needle.count {
            guard lowered[index] == needle[next] else { continue }
            positions.append(index)
            score += 1
            if index == last + 1 { score += 5 }
            if index >= nameStart { score += 2 }
            if index == 0 || "/_.-".contains(characters[index - 1]) { score += 4 }
            last = index
            next += 1
        }
        guard next == needle.count else { return nil }
        return FuzzyMatch(score: score - Double(characters.count) * 0.05, positions: positions)
    }
}
