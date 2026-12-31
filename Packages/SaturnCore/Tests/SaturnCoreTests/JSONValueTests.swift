import Foundation
import Testing
@testable import SaturnCore

@Suite struct JSONValueTests {
    private static func referenceDecode(_ text: String) -> JSONValue? {
        try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    private static func referenceCompactJSON(_ value: JSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    @Test func parsesPrimitivesAndWhitespace() {
        #expect(JSONValue.parse("null") == .null)
        #expect(JSONValue.parse("true") == .bool(true))
        #expect(JSONValue.parse("false") == .bool(false))
        #expect(JSONValue.parse(" \t\r\n { \n \"a\" \t : \r [ 1 , true , null , \"x\" ] } \n ") == .object([
            "a": .array([.number(1), .bool(true), .null, .string("x")]),
        ]))
        #expect(JSONValue.parse("[]") == .array([]))
        #expect(JSONValue.parse("{}") == .object([:]))
        #expect(JSONValue.parse("\u{FEFF}{\"bom\":true}") == .object(["bom": .bool(true)]))
    }

    @Test func duplicateKeysKeepTheFirstValueLikeJSONDecoder() {
        for raw in [#"{"a":1,"a":2}"#, #"{"a":1,"\u0061":2}"#, "{\"é\":1,\"e\u{301}\":2}", #"{"a":null,"a":2}"#, #"{"a":{"b":1},"a":{"b":2}}"#] {
            #expect(JSONValue.parse(raw) == Self.referenceDecode(raw), "input: \(raw)")
        }
        #expect(JSONValue.parse(#"{"a":1,"a":2}"#) == .object(["a": .number(1)]))
    }

    @Test func compactJSONSortsDecomposedKeysLikeJSONEncoder() {
        let value = JSONValue.object(["z": .number(1), "e\u{301}x": .number(2), "é": .number(3), "a\u{308}": .number(4), "ß": .number(5)])
        #expect(value.compactJSON == Self.referenceCompactJSON(value))
    }

    @Test func parsesStringsEscapesUnicodeAndSurrogatePairs() {
        let cases: [(String, String)] = [
            (#""""#, ""),
            (#""plain ascii 123""#, "plain ascii 123"),
            (#""\"\\\/\b\f\n\r\t""#, "\"\\/\u{08}\u{0C}\n\r\t"),
            (#""\u0000\u001f\u0041\u00e9\u2603""#, "\u{0000}\u{001F}Aé☃"),
            (#""\uD83D\uDE80""#, "🚀"),
            (#""\ud83d\ude80""#, "🚀"),
            (#""prefix \uD834\uDD1E middle \uD83D\uDE80\uD83C\uDF0D suffix""#, "prefix 𝄞 middle 🚀🌍 suffix"),
            (#""日本語 한국어 中文 🚀""#, "日本語 한국어 中文 🚀"),
        ]
        for (raw, expected) in cases {
            #expect(JSONValue.parse(raw) == .string(expected), "input: \(raw)")
            #expect(JSONValue.parse(raw) == Self.referenceDecode(raw), "parity failed for: \(raw)")
        }

        // Bridged NSString (non-contiguous UTF-8 storage) exercises fallback path
        let bridged = NSString(string: #"{"emoji":"\uD83D\uDE80","cjk":"日本語"}"#) as String
        #expect(JSONValue.parse(bridged) == .object(["emoji": .string("🚀"), "cjk": .string("日本語")]))
    }

    @Test func rejectsInvalidStringsSurrogatesAndControlCharacters() {
        var invalid = [
            #""unterminated"#,
            #""trailing backslash\"#,
            #""bad escape \x""#,
            #""bad escape \a""#,
            #""short hex \u123""#,
            #""bad hex \u123g""#,
            #""lone high \uD800""#,
            #""lone high \uDBFF""#,
            #""lone low \uDC00""#,
            #""lone low \uDFFF""#,
            #""high then ascii \uD83D\u0041""#,
            #""high then high \uD83D\uD83D""#,
            #""high then text \uD83Dabc""#,
        ]
        for byte: UInt8 in 0x00...0x1F {
            invalid.append("\"\(UnicodeScalar(byte))\"")
        }
        for raw in invalid {
            #expect(JSONValue.parse(raw) == nil, "should reject: \(raw.debugDescription)")
            #expect(Self.referenceDecode(raw) == nil, "reference should also reject: \(raw.debugDescription)")
        }
    }

    @Test func parsesValidNumbersAndRejectsInvalidNumbers() {
        let valid = [
            "0", "-0", "1", "-1", "42", "-42",
            "999999999999999", "-999999999999999",
            "9007199254740992", "9007199254740993",
            "0.0", "-0.0", "0.5", "-0.5", "0.0058",
            "1e-10", "1E+10", "1e308", "1.7976931348623157e308",
            "2.2250738585072014e-308", "5e-324", "1e-323",
            "0e-400", "0e500", "0.0e500",
            "12345678901234567890.5",
        ]
        for raw in valid {
            let parsed = JSONValue.parse(raw)
            let expected = Self.referenceDecode(raw)
            #expect(parsed == expected, "number mismatch for \(raw)")
            if raw == "-0" || raw == "-0.0" {
                #expect(parsed?.double?.sign == .minus, "sign bit lost for \(raw)")
            }
        }

        let invalid = [
            "", "   ", "-", "+", "+1", "00", "01", "-01", ".5", "1.", "-1.",
            "1e", "1E", "1e+", "1e-", "1.e1", "1e309", "-1e309",
            "1.7976931348623159e308", "1e-324", "1e-400", "-1e-400",
            "NaN", "Infinity", "-Infinity", "0x10",
        ]
        for raw in invalid {
            #expect(JSONValue.parse(raw) == nil, "should reject number: \(raw)")
            #expect(Self.referenceDecode(raw) == nil, "reference should also reject: \(raw)")
        }
    }

    @Test func deepNestingRoundTripsOrReturnsNilOnADaemonSizedStack() async {
        func array(_ depth: Int) -> String {
            String(repeating: "[", count: depth) + "1" + String(repeating: "]", count: depth)
        }
        func object(_ depth: Int) -> String {
            String(repeating: #"{"a":"#, count: depth) + "1" + String(repeating: "}", count: depth)
        }
        let accepted = [array(256), object(256)]
        let rejected = [257, 512, 1_000, 10_000].flatMap { [array($0), object($0)] }
        let passed = await withCheckedContinuation { continuation in
            let thread = Thread {
                let roundTrips = accepted.allSatisfy { JSONValue.parse($0)?.compactJSON == $0 }
                let refuses = rejected.allSatisfy { JSONValue.parse($0) == nil }
                continuation.resume(returning: roundTrips && refuses)
            }
            thread.stackSize = 512 * 1024
            thread.start()
        }
        #expect(passed)
    }

    @Test func parsesFourMegabyteToolResultString() throws {
        let unescapedBody = String(repeating: "0123456789abcdef", count: 262_144) // 4 MB
        let unescapedJSON = #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":""#
            + unescapedBody + #"","is_error":false}]}}"#
        let parsedUnescaped = try #require(JSONValue.parse(unescapedJSON))
        #expect(parsedUnescaped["message"]?["content"]?.array?.first?["content"]?.string == unescapedBody)

        let chunk = #"line with \"quotes\" and \n newline\t"#
        let escapedJSON = #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t2","content":""#
            + String(repeating: chunk, count: 120_000) + #"","is_error":false}]}}"#
        let parsedEscaped = try #require(JSONValue.parse(escapedJSON))
        let expectedChunk = "line with \"quotes\" and \n newline\t"
        let parsedContent = try #require(parsedEscaped["message"]?["content"]?.array?.first?["content"]?.string)
        #expect(parsedContent.utf8.count == expectedChunk.utf8.count * 120_000)
        #expect(parsedContent.hasPrefix(expectedChunk))
        #expect(parsedContent.hasSuffix(expectedChunk))
    }

    @Test func rejectsMalformedAndTruncatedStreamLines() {
        let validLines = ClaudeStreamTests.recorded.dropLast() + ClaudeStreamTests.streamed
        for line in validLines {
            // Every strict prefix of a complete JSON object line must fail cleanly
            var prefixEnd = line.startIndex
            for _ in 0..<min(line.count - 1, 24) {
                prefixEnd = line.index(after: prefixEnd)
                let truncated = String(line[..<prefixEnd])
                #expect(JSONValue.parse(truncated) == nil, "truncated prefix should fail: \(truncated)")
            }
            if line.count > 1 {
                let almostAll = String(line.dropLast())
                #expect(JSONValue.parse(almostAll) == nil)
            }
        }

        // Strict RFC 8259 rejects trailing commas
        #expect(JSONValue.parse("[1,]") == nil)
        #expect(JSONValue.parse(#"{"a":1,}"#) == nil)

        let bad = [
            "", "   ", "{", "}", "[", "]", "{,}", "[,]",
            #"{"a" 1}"#, "{1:2}", "[1 2]",
            "truefalse", "null1", "{} {}", "{}x", "tru", "fals", "nul",
            #"{"a"::1}"#, #"{"a":}"#, "[,1]", "[1,,2]",
        ]
        for raw in bad {
            #expect(JSONValue.parse(raw) == nil, "should reject: \(raw)")
            #expect(Self.referenceDecode(raw) == nil, "reference should also reject: \(raw)")
        }
    }

    @Test func compactJSONMatchesJSONEncoderByteForByte() {
        var controlStrings: [JSONValue] = []
        for byte: UInt8 in 0x00...0x22 {
            controlStrings.append(.string(String(UnicodeScalar(byte))))
        }
        controlStrings.append(contentsOf: [
            .string("\\"), .string("/"), .string("http://example.com/a/b"),
            .string("\u{7F}"), .string("\u{2028}"), .string("\u{2029}"),
            .string("Hello \"world\"\nline2\t\\path\\ 🚀 日本語"),
        ])

        let numbers: [Double] = [
            0.0, -0.0, 1.0, -1.0, 42.0, -42.0, 0.5, 0.0058, 0.0001, 1e-5, 1e-10,
            999_999_999_999_999.0, 1e15, 9_007_199_254_740_991.0, 9_007_199_254_740_992.0,
            -9_007_199_254_740_992.0, 9_007_199_254_740_994.0, 1e16, 1e20, 1e308,
            Double(Int64.max), Double(Int64.min), Double.leastNonzeroMagnitude,
            Double.greatestFiniteMagnitude, 3.141592653589793,
        ]

        let values: [JSONValue] = [
            .null, .bool(true), .bool(false), .array([]), .object([:]),
            .array(controlStrings),
            .array(numbers.map(JSONValue.number)),
            .object([
                "z": .number(1), "a": .number(2), "A": .number(3), "_": .number(4),
                "-": .number(5), "0": .number(6), "ä": .number(7), "é": .number(8),
                "🚀": .number(9), "\u{E000}": .number(10), "\u{FFFF}": .number(11),
            ]),
            .object(["single": .string("value")]),
        ]

        for value in values {
            let actual = value.compactJSON
            let expected = Self.referenceCompactJSON(value)
            #expect(actual == expected, "compactJSON mismatch:\nactual:   \(actual)\nexpected: \(expected)")
            #expect(JSONValue.parse(actual) == value)
        }

        // Non-finite numbers match JSONEncoder failure behavior (empty string)
        let nonFinite: [JSONValue] = [
            .number(.nan),
            .number(.infinity),
            .number(-.infinity),
            .array([.number(1), .number(.nan)]),
            .object(["ok": .number(1), "bad": .number(.infinity)]),
        ]
        for value in nonFinite {
            #expect(value.compactJSON == "")
            #expect(Self.referenceCompactJSON(value) == "")
        }
    }

    @Test func fuzzParityAgainstJSONDecoderAndJSONEncoder() throws {
        var rng = SeededRNG(seed: 0x5A70_9001_CAFE_BEEF)

        // 300 randomly generated diverse JSON documents
        for i in 0..<300 {
            let generated = rng.randomValue(depth: 0)
            let encoded = Self.referenceCompactJSON(generated)
            #expect(generated.compactJSON == encoded, "compactJSON mismatch at iteration \(i)")

            let parsed = JSONValue.parse(encoded)
            let decoded = Self.referenceDecode(encoded)
            #expect(parsed == decoded, "parse mismatch at iteration \(i) on \(encoded)")
            #expect(parsed == generated, "round-trip mismatch at iteration \(i)")

            // Also verify Codable init(from:) path directly
            let codableDecoded = try JSONDecoder().decode(JSONValue.self, from: Data(encoded.utf8))
            #expect(codableDecoded == generated)
        }

        // All recorded & streamed Claude lines parity
        for line in ClaudeStreamTests.recorded + ClaudeStreamTests.streamed + ClaudeStreamTests.subagent {
            let parsed = JSONValue.parse(line)
            let decoded = Self.referenceDecode(line)
            #expect(parsed == decoded, "Claude line mismatch: \(line)")
            if let parsed {
                #expect(parsed.compactJSON == Self.referenceCompactJSON(parsed))
            }
        }

        // 150 randomly mutated / corrupted inputs parity
        let seeds = [
            #"{"a":[1,2,3],"b":"hello\nworld","c":true,"d":null}"#,
            #"{"nested":{"x":-0.0058,"y":1e-10,"emoji":"\uD83D\uDE80"}}"#,
            #"[false,true,null,0,-1,9007199254740992,""]"#,
        ]
        for i in 0..<150 {
            let base = seeds[i % seeds.count]
            let mutated = rng.mutate(base)
            #expect(JSONValue.parse(mutated) == Self.referenceDecode(mutated), "mutation parity mismatch for: \(mutated.debugDescription)")
        }
    }
}

private struct SeededRNG {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state
    }

    mutating func nextInt(_ upperBound: Int) -> Int {
        Int(next() % UInt64(upperBound))
    }

    mutating func randomString() -> String {
        let alphabet: [Character] = [
            "a", "b", "Z", "0", "9", " ", "\"", "\\", "/", "\n", "\t", "\r",
            "\u{08}", "\u{0C}", "\u{00}", "\u{1F}", "é", "日", "🚀", "𝄞",
        ]
        let length = nextInt(12)
        var result = ""
        for _ in 0..<length {
            result.append(alphabet[nextInt(alphabet.count)])
        }
        return result
    }

    mutating func randomNumber() -> Double {
        let samples: [Double] = [
            0, -0.0, 1, -1, 42, -999, 0.5, 0.0058, -123.456, 1e-10, 1e15, 1e16, 1e100,
            9_007_199_254_740_992.0, -9_007_199_254_740_992.0,
        ]
        if nextInt(2) == 0 {
            return samples[nextInt(samples.count)]
        }
        return Double(Int64(bitPattern: next()) % 100_000) / Double(1 + nextInt(100))
    }

    mutating func randomValue(depth: Int) -> JSONValue {
        let kind = depth >= 4 ? nextInt(4) : nextInt(6)
        switch kind {
        case 0: return .null
        case 1: return .bool(nextInt(2) == 0)
        case 2: return .number(randomNumber())
        case 3: return .string(randomString())
        case 4:
            let count = nextInt(5)
            return .array((0..<count).map { _ in randomValue(depth: depth + 1) })
        default:
            let count = nextInt(5)
            var dict: [String: JSONValue] = [:]
            for _ in 0..<count {
                dict[randomString()] = randomValue(depth: depth + 1)
            }
            return .object(dict)
        }
    }

    mutating func mutate(_ text: String) -> String {
        var bytes = Array(text.utf8)
        guard !bytes.isEmpty else { return text }
        switch nextInt(4) {
        case 0: // truncate
            let cut = nextInt(bytes.count)
            bytes = Array(bytes.prefix(cut))
        case 1: // delete a byte
            bytes.remove(at: nextInt(bytes.count))
        case 2: // insert ASCII byte
            let choices: [UInt8] = [0x22, 0x5C, 0x2C, 0x3A, 0x5B, 0x5D, 0x7B, 0x7D, 0x30, 0x2D, 0x2E, 0x65, 0x0A, 0x00, 0x78]
            bytes.insert(choices[nextInt(choices.count)], at: nextInt(bytes.count + 1))
        default: // replace a byte
            let choices: [UInt8] = [0x22, 0x5C, 0x2C, 0x3A, 0x30, 0x2D, 0x65, 0x78, 0x01]
            bytes[nextInt(bytes.count)] = choices[nextInt(choices.count)]
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}
