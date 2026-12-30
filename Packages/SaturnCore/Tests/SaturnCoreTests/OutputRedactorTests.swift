import Foundation
import Testing
@testable import SaturnCore

@Suite struct OutputRedactorTests {
    @Test func replacesEveryOccurrenceWithThePlaceholder() {
        let redactor = OutputRedactor(values: ["API_TOKEN": "s3cr3t-token"])
        #expect(redactor.redact("a s3cr3t-token b s3cr3t-token") == "a [redacted:API_TOKEN] b [redacted:API_TOKEN]")
    }

    @Test func ignoresValuesShorterThanFourCharacters() {
        let redactor = OutputRedactor(values: ["SHORT": "abc", "EMPTY": "", "OK": "abcd"])
        #expect(redactor.redact("abc abcd") == "abc [redacted:OK]")
    }

    @Test func emptyMapLeavesTextUnchanged() {
        let redactor = OutputRedactor(values: [:])
        #expect(redactor.isEmpty)
        #expect(redactor.redact("anything at all") == "anything at all")
        #expect(redactor.redact(Data("bytes".utf8)) == Data("bytes".utf8))
        var stream = redactor.stream()
        #expect(stream.feed(Data("chunk".utf8)) == Data("chunk".utf8))
        #expect(stream.finish().isEmpty)
    }

    @Test func overlappingValuesPreferTheLongest() {
        let redactor = OutputRedactor(values: ["INNER": "token", "OUTER": "my-token-value", "TAIL": "value-x"])
        #expect(redactor.redact("my-token-value-x token") == "[redacted:OUTER]-x [redacted:INNER]")
    }

    @Test func placeholdersAreNotRedactedAgain() {
        let redactor = OutputRedactor(values: ["LONG": "abcdefgh", "WORD": "redacted"])
        #expect(redactor.redact("abcdefgh redacted") == "[redacted:LONG] [redacted:WORD]")
    }

    @Test func redactsMultilineTextAndValuesWithNewlines() {
        let redactor = OutputRedactor(values: ["KEY": "line1\nline2", "PASS": "hunter22"])
        let text = "start\nline1\nline2\nmid hunter22\nend hunter22"
        #expect(redactor.redact(text) == "start\n[redacted:KEY]\nmid [redacted:PASS]\nend [redacted:PASS]")
        #expect(redactor.redact(lines: ["x hunter22", "clean"]) == ["x [redacted:PASS]", "clean"])
    }

    @Test func redactsData() {
        let redactor = OutputRedactor(values: ["PASS": "hunter22"])
        #expect(redactor.redact(Data("pw=hunter22".utf8)) == Data("pw=[redacted:PASS]".utf8))
    }

    @Test func streamingHandlesValuesSplitAcrossChunks() {
        let redactor = OutputRedactor(values: ["PASS": "hunter22", "TOKEN": "tok-123456"])
        let text = "before hunter22 middle tok-123456 after hunter22"
        for chunkSize in 1...12 {
            var stream = redactor.stream()
            var output = Data()
            var bytes = Array(text.utf8)[...]
            while !bytes.isEmpty {
                output.append(stream.feed(Data(bytes.prefix(chunkSize))))
                bytes = bytes.dropFirst(chunkSize)
            }
            output.append(stream.finish())
            let result = String(decoding: output, as: UTF8.self)
            #expect(result == "before [redacted:PASS] middle [redacted:TOKEN] after [redacted:PASS]", "chunk size \(chunkSize)")
            #expect(!result.contains("hunter22"))
        }
    }

    @Test func streamingNeverEmitsAPartialValue() {
        var stream = OutputRedactor(values: ["PASS": "hunter22"]).stream()
        let first = String(decoding: stream.feed(Data("xx hunt".utf8)), as: UTF8.self)
        #expect(!first.contains("hunt"))
        let rest = String(decoding: stream.feed(Data("er22 yy".utf8)) + stream.finish(), as: UTF8.self)
        #expect(first + rest == "xx [redacted:PASS] yy")
    }

    @Test func streamingMatchesOneShotRedactionForOverlaps() {
        let redactor = OutputRedactor(values: ["INNER": "token", "OUTER": "my-token-value"])
        let text = "my-token-value token my-token tokentoken"
        var stream = redactor.stream()
        var output = Data()
        for byte in text.utf8 { output.append(stream.feed(Data([byte]))) }
        output.append(stream.finish())
        #expect(String(decoding: output, as: UTF8.self) == redactor.redact(text))
    }
}
