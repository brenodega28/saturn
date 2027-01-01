import Foundation

struct ShellCommandLine {
    struct Command: Hashable {
        var words: [String] = []
        var redirects: [String] = []
        var ending = ""
        var nested = false
        var holdsValues = false

        var text: String { words.joined(separator: " ") }
        var isEmpty: Bool { words.isEmpty && redirects.isEmpty }

        fileprivate var openedCases: Int {
            switch words.first(where: { !ShellParser.leadingKeywords.contains($0) }) {
            case "case": 1
            case "esac": -1
            default: 0
            }
        }
    }

    let commands: [Command]

    init(_ source: String) {
        var parser = ShellParser(source)
        commands = parser.parse(until: nil)
    }
}

private struct ShellParser {
    struct Heredoc {
        var delimiter: String
        var expands: Bool
        var stripsTabs: Bool
    }

    static let operators: Set<Character> = [" ", "\t", "\n", ";", "&", "|", "(", ")", "<", ">"]
    static let leadingKeywords: Set<String> = ["{", "!", "if", "elif", "while", "until", "then", "do", "else", "time"]
    static let ansiEscapes: [Character: Character] = [
        "a": "\u{07}", "b": "\u{08}", "e": "\u{1B}", "E": "\u{1B}", "f": "\u{0C}", "n": "\n", "r": "\r", "t": "\t", "v": "\u{0B}",
    ]

    let characters: [Character]
    var index = 0
    var heredocs: [Heredoc] = []
    var subshells = 0
    var arithmeticEnd = 0

    init(_ source: String) {
        characters = source.unicodeScalars.map(Character.init)
    }

    func peek(_ offset: Int = 0) -> Character? {
        index + offset < characters.count ? characters[index + offset] : nil
    }

    var startsProcessSubstitution: Bool { (peek() == "<" || peek() == ">") && peek(1) == "(" }

    mutating func skipBlanks() {
        while let character = peek(), character == " " || character == "\t" { index += 1 }
    }

    mutating func parse(until closer: Character?) -> [ShellCommandLine.Command] {
        var commands: [ShellCommandLine.Command] = []
        var current = ShellCommandLine.Command()
        var depth = 0
        var openCases = 0
        var valuesEnd = 0
        var arrayDepth: Int?
        var arrayStart = 0
        func abandonArray() {
            guard arrayDepth != nil else { return }
            arrayDepth = nil
            for position in arrayStart..<commands.count { commands[position].holdsValues = false }
        }
        func finish(_ ending: String) {
            if ending != "\n", ending != ")" { abandonArray() }
            current.ending = ending
            current.nested = subshells > 0 || depth > 0
            current.holdsValues = arrayDepth != nil || index <= valuesEnd
            if !current.isEmpty { commands.append(current) }
            openCases = max(0, openCases + current.openedCases)
            current = ShellCommandLine.Command()
        }
        while let character = peek() {
            let next = peek(1)
            switch character {
            case " ", "\t":
                index += 1
            case ")" where depth == 0 && closer == ")" && openCases + current.openedCases <= 0:
                index += 1
                finish(")")
                return commands
            case "\n":
                index += 1
                finish("\n")
                commands += readHeredocBodies()
            case "#":
                while let skipped = peek(), skipped != "\n" { index += 1 }
            case "&" where next == ">":
                readRedirect(into: &current, commands: &commands)
            case ";", "&", "|":
                index += 1
                let doubled = next == character || (character == "|" && next == "&")
                if doubled { index += 1 }
                finish(doubled ? String([character, next!]) : String(character))
            case "(":
                let arithmetic = index > 0 && characters[index - 1] == "(" ? arithmeticClose() : nil
                let opensArray = opensArray(after: current.words.last)
                if let arithmetic { arithmeticEnd = max(arithmeticEnd, arithmetic) }
                index += 1
                finish("(")
                depth += 1
                if let arithmetic, isPlainArithmetic(index..<arithmetic) { valuesEnd = arithmetic + 1 }
                if opensArray {
                    arrayDepth = depth
                    arrayStart = commands.count
                }
            case ")":
                index += 1
                finish(")")
                if arrayDepth == depth { arrayDepth = nil }
                depth = max(0, depth - 1)
            case "<":
                abandonArray()
                readInput(into: &current, commands: &commands)
            case ">":
                abandonArray()
                readRedirect(into: &current, commands: &commands)
            default:
                if let word = readWord(into: &commands) { current.words.append(word) }
            }
        }
        finish("")
        return commands
    }

    mutating func parseSubshell() -> [ShellCommandLine.Command] {
        subshells += 1
        defer { subshells -= 1 }
        return parse(until: ")")
    }

    func arithmeticClose() -> Int? {
        var depth = 0
        for position in characters.indices.dropFirst(index + 1) {
            switch characters[position] {
            case "(":
                depth += 1
            case ")" where depth == 0:
                return characters.indices.contains(position + 1) && characters[position + 1] == ")" ? position : nil
            case ")":
                depth -= 1
            default:
                break
            }
        }
        return nil
    }

    func isPlainArithmetic(_ range: Range<Int>) -> Bool {
        let text = characters[range]
        return !text.contains { "'\"\\`;\n".contains($0) } && text.count { $0 == "{" } == text.count { $0 == "}" }
    }

    func opensArray(after word: String?) -> Bool {
        guard index > 0, characters[index - 1] == "=", var name = word?.dropLast() else { return false }
        if name.last == "+" { name.removeLast() }
        return name.first.map { $0.isLetter || $0 == "_" } == true && name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    mutating func readInput(into current: inout ShellCommandLine.Command, commands: inout [ShellCommandLine.Command]) {
        switch (peek(1), peek(2)) {
        case ("(", _):
            index += 2
            commands += parseSubshell()
            current.words.append("<(…)")
        case ("<", _) where index < arithmeticEnd:
            index += 2
        case ("<", "<"):
            index += 3
            skipBlanks()
            _ = readWord(into: &commands)
        case ("<", _):
            index += 2
            readHeredocStart(commands: &commands)
        default:
            index += 1
            if peek() == "&" { index += 1 }
            skipBlanks()
            _ = readWord(into: &commands)
        }
    }

    mutating func readRedirect(into current: inout ShellCommandLine.Command, commands: inout [ShellCommandLine.Command]) {
        if peek() == "&" { index += 1 }
        index += 1
        if peek() == "(" {
            index += 1
            commands += parseSubshell()
            return
        }
        if peek() == ">" || peek() == "|" { index += 1 }
        var duplicates = false
        if peek() == "&" {
            index += 1
            duplicates = true
        }
        skipBlanks()
        guard let target = readWord(into: &commands) else { return }
        if duplicates, target == "-" || target.allSatisfy(\.isNumber) { return }
        current.redirects.append(target)
    }

    mutating func readHeredocStart(commands: inout [ShellCommandLine.Command]) {
        var stripsTabs = false
        if peek() == "-" {
            stripsTabs = true
            index += 1
        }
        skipBlanks()
        let start = index
        guard let delimiter = readWord(into: &commands) else { return }
        let quoted = characters[start..<min(index, characters.count)].contains { $0 == "'" || $0 == "\"" || $0 == "\\" }
        heredocs.append(Heredoc(delimiter: delimiter, expands: !quoted, stripsTabs: stripsTabs))
    }

    mutating func readHeredocBodies() -> [ShellCommandLine.Command] {
        var found: [ShellCommandLine.Command] = []
        let pending = heredocs
        heredocs = []
        for heredoc in pending {
            let start = index
            var body = ""
            var isClosed = false
            while index < characters.count {
                var line = readHeredocLine(joinsContinuations: heredoc.expands)
                if heredoc.stripsTabs { line = String(line.drop { $0 == "\t" }) }
                isClosed = line.utf8.elementsEqual(heredoc.delimiter.utf8)
                if isClosed { break }
                body += line + "\n"
            }
            if !isClosed { index = start }
            guard heredoc.expands else { continue }
            var parser = ShellParser(body)
            var ignored = ""
            parser.readQuoted(into: &ignored, commands: &found, terminator: nil)
        }
        return found
    }

    mutating func readHeredocLine(joinsContinuations: Bool) -> String {
        var line = ""
        while let character = peek(), character != "\n" {
            index += 1
            guard joinsContinuations, character == "\\", let next = peek() else {
                line.append(character)
                continue
            }
            index += 1
            if next != "\n" { line += String([character, next]) }
        }
        index += 1
        return line
    }

    mutating func readWord(into commands: inout [ShellCommandLine.Command]) -> String? {
        var word = ""
        var quoted = false
        while let character = peek(), !Self.operators.contains(character) || (!word.isEmpty && startsProcessSubstitution) {
            switch character {
            case "\\":
                if let next = peek(1), next != "\n" { word.append(next) }
                index += 2
            case "'":
                quoted = true
                index += 1
                while let inner = peek(), inner != "'" {
                    word.append(inner)
                    index += 1
                }
                index += 1
            case "\"":
                quoted = true
                index += 1
                readQuoted(into: &word, commands: &commands, terminator: "\"")
            case "$" where peek(1) == "'":
                quoted = true
                index += 2
                readAnsiQuoted(into: &word)
            case "$" where peek(1) == "\"":
                index += 1
            default:
                if readExpansion(into: &word, commands: &commands, quoted: false) { continue }
                word.append(character)
                index += 1
            }
        }
        if word.isEmpty && !quoted { return nil }
        if !quoted, word.allSatisfy(\.isNumber), peek() == ">" || peek() == "<" { return nil }
        return word
    }

    mutating func readQuoted(into word: inout String, commands: inout [ShellCommandLine.Command], terminator: Character?) {
        while let character = peek() {
            if character == terminator {
                index += 1
                return
            }
            switch character {
            case "\\":
                if let next = peek(1) {
                    if !"\"\\$`\n".contains(next) { word.append(character) }
                    if next != "\n" { word.append(next) }
                }
                index += 2
            default:
                if readExpansion(into: &word, commands: &commands, quoted: true) { continue }
                word.append(character)
                index += 1
            }
        }
    }

    mutating func readExpansion(into word: inout String, commands: inout [ShellCommandLine.Command], quoted: Bool) -> Bool {
        switch (peek(), peek(1)) {
        case ("`", _):
            index += 1
            commands += readBackticks()
            word += "`…`"
        case ("$", "("):
            index += 2
            commands += parseSubshell()
            word += "$(…)"
        case ("<", "("), (">", "("):
            guard !quoted else { return false }
            index += 2
            commands += parseSubshell()
            word += "<(…)"
        case ("$", "{"):
            readParameter(into: &word, commands: &commands, quoted: quoted)
        default:
            return false
        }
        return true
    }

    mutating func readParameter(into word: inout String, commands: inout [ShellCommandLine.Command], quoted: Bool) {
        index += 2
        let start = index
        let runsCommands = peek().map { " \t\n|".contains($0) } ?? false
        let operation = characters[start...].drop { $0.isLetter || $0.isNumber || $0 == "_" }.first
        let singleQuotes = !quoted || operation.map { "%#/".contains($0) } ?? false
        word += "${"
        while let character = peek(), character != "}" {
            switch character {
            case "\\":
                word.append(character)
                if let next = peek(1) { word.append(next) }
                index += 2
            case "'" where singleQuotes:
                index += 1
                while let inner = peek(), inner != "'" {
                    word.append(inner)
                    index += 1
                }
                index += 1
            case "$" where singleQuotes && peek(1) == "'":
                index += 2
                readAnsiQuoted(into: &word)
            case "\"":
                index += 1
                readQuoted(into: &word, commands: &commands, terminator: "\"")
            default:
                if readExpansion(into: &word, commands: &commands, quoted: quoted) { continue }
                word.append(character)
                index += 1
            }
        }
        if runsCommands { commands += nestedCommands(String(characters[start..<min(index, characters.count)])) }
        if peek() == "}" { word.append("}") }
        index += 1
    }

    mutating func readAnsiQuoted(into word: inout String) {
        while let character = peek(), character != "'" {
            index += 1
            guard character == "\\", let escape = peek() else {
                word.append(character)
                continue
            }
            index += 1
            switch escape {
            case "x": word.append(readCharacterCode(radix: 16, digits: 2))
            case "u": word.append(readCharacterCode(radix: 16, digits: 4))
            case "U": word.append(readCharacterCode(radix: 16, digits: 8))
            case "0"..."7":
                index -= 1
                word.append(readCharacterCode(radix: 8, digits: 3))
            default: word.append(Self.ansiEscapes[escape] ?? escape)
            }
        }
        index += 1
    }

    mutating func readCharacterCode(radix: Int, digits: Int) -> Character {
        var code: UInt32 = 0
        for _ in 0..<digits {
            guard let digit = peek().flatMap({ UInt32(String($0), radix: radix) }) else { break }
            code = code &* UInt32(radix) &+ digit
            index += 1
        }
        return Unicode.Scalar(code).map(Character.init) ?? "\u{FFFD}"
    }

    mutating func readBackticks() -> [ShellCommandLine.Command] {
        var inner = ""
        while let character = peek(), character != "`" {
            if character == "\\", let next = peek(1), "`\\$".contains(next) {
                inner.append(next)
                index += 2
                continue
            }
            inner.append(character)
            index += 1
        }
        index += 1
        return nestedCommands(inner)
    }

    func nestedCommands(_ source: String) -> [ShellCommandLine.Command] {
        ShellCommandLine(source).commands.map { command in
            var nested = command
            nested.nested = true
            return nested
        }
    }
}
