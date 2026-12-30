import Foundation
import os

private struct CompiledPathGlob: Sendable {
    private enum FastKind: Sendable {
        case containsSegment([UInt8])      // **/seg/**
        case directoryPrefix([UInt8])      // dir/**
        case basenameSuffix([UInt8])       // *.ext
        case exact([UInt8])                // literal path without wildcards
        case general([UInt8])              // general UTF-8 glob matcher
    }

    private let kind: FastKind
    private let matchesBasename: Bool

    init(_ pattern: String) {
        let trimmed = pattern.hasPrefix("/") ? String(pattern.dropFirst()) : pattern
        let directoryPattern = trimmed.hasSuffix("/") ? trimmed + "**" : trimmed
        self.matchesBasename = !directoryPattern.contains("/")

        if directoryPattern.hasPrefix("**/"), directoryPattern.hasSuffix("/**") {
            let middle = directoryPattern.dropFirst(3).dropLast(3)
            if !middle.isEmpty && !middle.contains("*") && !middle.contains("?") {
                self.kind = .containsSegment(Array(middle.utf8))
                return
            }
        }
        if directoryPattern.hasSuffix("/**") {
            let prefix = directoryPattern.dropLast(3)
            if !prefix.isEmpty && !prefix.contains("*") && !prefix.contains("?") {
                self.kind = .directoryPrefix(Array(prefix.utf8) + [0x2F])
                return
            }
        }
        if matchesBasename && directoryPattern.hasPrefix("*") {
            let suffix = directoryPattern.dropFirst()
            if !suffix.contains("*") && !suffix.contains("?") {
                self.kind = .basenameSuffix(Array(suffix.utf8))
                return
            }
        }
        if !directoryPattern.contains("*") && !directoryPattern.contains("?") {
            self.kind = .exact(Array(directoryPattern.utf8))
            return
        }
        self.kind = .general(Array(directoryPattern.utf8))
    }

    func matches(_ path: String) -> Bool {
        let utf8 = path.utf8
        var start = utf8.startIndex
        if utf8.count >= 2, utf8[start] == 0x2E {
            let second = utf8.index(after: start)
            if utf8[second] == 0x2F { start = utf8.index(after: second) }
        }
        let slice = utf8[start..<utf8.endIndex]

        switch kind {
        case .containsSegment(let seg):
            return Self.matchesSegment(slice, segment: seg)
        case .directoryPrefix(let prefix):
            return slice.starts(with: prefix)
        case .basenameSuffix(let suffix):
            let base = Self.basename(of: slice)
            return base.count >= suffix.count && base.suffix(suffix.count).elementsEqual(suffix)
        case .exact(let literal):
            if slice.elementsEqual(literal) { return true }
            if matchesBasename { return Self.basename(of: slice).elementsEqual(literal) }
            return false
        case .general(let pat):
            if Self.matchGlob(pat, Array(slice)) { return true }
            if matchesBasename {
                let base = Self.basename(of: slice)
                if base.startIndex != slice.startIndex {
                    return Self.matchGlob(pat, Array(base))
                }
            }
            return false
        }
    }

    private static func basename(of slice: String.UTF8View.SubSequence) -> String.UTF8View.SubSequence {
        var i = slice.endIndex
        while i > slice.startIndex {
            let prev = slice.index(before: i)
            if slice[prev] == 0x2F { return slice[i..<slice.endIndex] }
            i = prev
        }
        return slice
    }

    private static func matchesSegment(_ slice: String.UTF8View.SubSequence, segment: [UInt8]) -> Bool {
        // Matches `(?:.*/)?segment/.*`
        let segCount = segment.count
        let total = slice.count
        guard total > segCount else { return false }
        var idx = slice.startIndex
        var remaining = total
        while remaining > segCount {
            if slice[idx..<slice.endIndex].starts(with: segment) {
                let afterSeg = slice.index(idx, offsetBy: segCount)
                if afterSeg < slice.endIndex && slice[afterSeg] == 0x2F {
                    return true
                }
            }
            // Advance to byte after next '/'
            while idx < slice.endIndex && slice[idx] != 0x2F {
                idx = slice.index(after: idx)
                remaining -= 1
            }
            guard idx < slice.endIndex else { return false }
            idx = slice.index(after: idx)
            remaining -= 1
        }
        return false
    }

    private static func matchGlob(_ pattern: [UInt8], _ text: [UInt8]) -> Bool {
        var pi = 0, ti = 0
        var stack: [(Int, Int)] = []
        let pn = pattern.count, tn = text.count

        while true {
            if pi < pn {
                let c = pattern[pi]
                if c == 0x2A { // '*'
                    if pi + 1 < pn && pattern[pi + 1] == 0x2A {
                        // '**'
                        if pi + 2 < pn && pattern[pi + 2] == 0x2F {
                            // '**/' matches zero or more directories (`(?:.*/)?`)
                            let nextPi = pi + 3
                            // Try matching zero directories first; backtrack to consume up to next '/'
                            var scan = ti
                            while scan < tn {
                                if text[scan] == 0x2F {
                                    stack.append((nextPi, scan + 1))
                                }
                                scan += 1
                            }
                            pi = nextPi
                            continue
                        } else {
                            // '**' matches anything (`.*`)
                            let nextPi = pi + 2
                            if nextPi == pn { return true }
                            for pos in (ti...tn).reversed() {
                                stack.append((nextPi, pos))
                            }
                            if let next = stack.popLast() {
                                pi = next.0; ti = next.1; continue
                            }
                            return false
                        }
                    } else {
                        // Single '*' matches `[^/]*`
                        let nextPi = pi + 1
                        var scan = ti
                        var positions: [Int] = [ti]
                        while scan < tn && text[scan] != 0x2F {
                            scan += 1
                            positions.append(scan)
                        }
                        for pos in positions.reversed() {
                            stack.append((nextPi, pos))
                        }
                        if let next = stack.popLast() {
                            pi = next.0; ti = next.1; continue
                        }
                        return false
                    }
                } else if c == 0x3F { // '?' matches `[^/]`
                    if ti < tn && text[ti] != 0x2F {
                        pi += 1; ti += 1; continue
                    }
                } else if ti < tn && text[ti] == c {
                    pi += 1; ti += 1; continue
                }
            } else if ti == tn {
                return true
            }

            if let next = stack.popLast() {
                pi = next.0; ti = next.1
            } else {
                return false
            }
        }
    }
}

private enum CompiledGlobCache {
    private static let cache = OSAllocatedUnfairLock<[String: CompiledPathGlob]>(initialState: [:])

    static func matches(_ pattern: String, path: String) -> Bool {
        let compiled = cache.withLock { store -> CompiledPathGlob in
            if let existing = store[pattern] { return existing }
            let built = CompiledPathGlob(pattern)
            if store.count > 1024 { store.removeAll(keepingCapacity: true) }
            store[pattern] = built
            return built
        }
        return compiled.matches(path)
    }
}

public enum RiskTier: String, Sendable, Hashable, Codable, CaseIterable, Comparable {
    case core
    case standard
    case low

    public static func < (lhs: RiskTier, rhs: RiskTier) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }
}

public struct ReviewPolicy: Sendable, Hashable, Codable {
    public static let fileName = "review.yaml"

    public struct SizeGuard: Sendable, Hashable, Codable {
        public var maxLines: Int
        public var maxFiles: Int

        public init(maxLines: Int = 400, maxFiles: Int = 25) {
            self.maxLines = maxLines
            self.maxFiles = maxFiles
        }

        enum CodingKeys: String, CodingKey {
            case maxLines = "max_lines"
            case maxFiles = "max_files"
        }

        public init(from decoder: Decoder) throws {
            let defaults = SizeGuard()
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.maxLines = try container.decodeIfPresent(Int.self, forKey: .maxLines) ?? defaults.maxLines
            self.maxFiles = try container.decodeIfPresent(Int.self, forKey: .maxFiles) ?? defaults.maxFiles
        }
    }

    public struct Gates: Sendable, Hashable, Codable {
        public var secrets: Bool
        public var dependencies: Bool
        public var maxDuplicateLines: Int
        public var maxComplexityIncrease: Int

        public init(secrets: Bool = true, dependencies: Bool = true, maxDuplicateLines: Int = 20, maxComplexityIncrease: Int = 25) {
            self.secrets = secrets
            self.dependencies = dependencies
            self.maxDuplicateLines = maxDuplicateLines
            self.maxComplexityIncrease = maxComplexityIncrease
        }

        enum CodingKeys: String, CodingKey {
            case secrets, dependencies
            case maxDuplicateLines = "max_duplicate_lines"
            case maxComplexityIncrease = "max_complexity_increase"
        }

        public init(from decoder: Decoder) throws {
            let defaults = Gates()
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.secrets = try container.decodeIfPresent(Bool.self, forKey: .secrets) ?? defaults.secrets
            self.dependencies = try container.decodeIfPresent(Bool.self, forKey: .dependencies) ?? defaults.dependencies
            self.maxDuplicateLines = try container.decodeIfPresent(Int.self, forKey: .maxDuplicateLines) ?? defaults.maxDuplicateLines
            self.maxComplexityIncrease = try container.decodeIfPresent(Int.self, forKey: .maxComplexityIncrease) ?? defaults.maxComplexityIncrease
        }
    }

    public struct RiskTiers: Sendable, Hashable, Codable {
        public static let defaultCore = ["**/auth/**", "**/payments/**", "**/billing/**", "**/security/**", "**/migrations/**", ".github/workflows/**"]
        public static let defaultLow = ["docs/**", "*.md"]

        public var core: [String]
        public var low: [String]
        public var coreLabels: [String]

        public init(core: [String] = defaultCore, low: [String] = defaultLow, coreLabels: [String] = ["security"]) {
            self.core = core
            self.low = low
            self.coreLabels = coreLabels
        }

        enum CodingKeys: String, CodingKey {
            case core, low
            case coreLabels = "core_labels"
        }

        public init(from decoder: Decoder) throws {
            let defaults = RiskTiers()
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.core = try container.decodeIfPresent([String].self, forKey: .core) ?? defaults.core
            self.low = try container.decodeIfPresent([String].self, forKey: .low) ?? defaults.low
            self.coreLabels = try container.decodeIfPresent([String].self, forKey: .coreLabels) ?? defaults.coreLabels
        }

        public func tier(of path: String, labels: [String] = []) -> RiskTier {
            if core.contains(where: { CompiledGlobCache.matches($0, path: path) }) {
                return .core
            }
            if !labels.isEmpty {
                let lowered = Set(labels.map { $0.lowercased() })
                if coreLabels.contains(where: { lowered.contains($0.lowercased()) }) {
                    return .core
                }
            }
            if low.contains(where: { CompiledGlobCache.matches($0, path: path) }) { return .low }
            return .standard
        }
    }

    public struct Reviewer: Sendable, Hashable, Codable {
        public var minConfidence: Double
        public var suppressedCategories: [String]

        public init(minConfidence: Double = 0.6, suppressedCategories: [String] = ["style", "nit"]) {
            self.minConfidence = minConfidence
            self.suppressedCategories = suppressedCategories
        }

        enum CodingKeys: String, CodingKey {
            case minConfidence = "min_confidence"
            case suppressedCategories = "suppressed_categories"
        }

        public init(from decoder: Decoder) throws {
            let defaults = Reviewer()
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.minConfidence = try container.decodeIfPresent(Double.self, forKey: .minConfidence) ?? defaults.minConfidence
            self.suppressedCategories = try container.decodeIfPresent([String].self, forKey: .suppressedCategories) ?? defaults.suppressedCategories
        }

        public func hides(confidence: Double?, category: String?) -> Bool {
            if let category, suppressedCategories.contains(where: { $0.caseInsensitiveCompare(category) == .orderedSame }) { return true }
            if let confidence, confidence < minConfidence { return true }
            return false
        }
    }

    public struct Evidence: Sendable, Hashable, Codable {
        public static let defaultUIPaths = ["*.tsx", "*.jsx", "*.vue", "*.svelte", "*.css", "*.scss", "*.html", "*View.swift"]

        public var uiPaths: [String]
        public var performanceLabels: [String]

        public init(uiPaths: [String] = defaultUIPaths, performanceLabels: [String] = ["performance", "perf"]) {
            self.uiPaths = uiPaths
            self.performanceLabels = performanceLabels
        }

        enum CodingKeys: String, CodingKey {
            case uiPaths = "ui_paths"
            case performanceLabels = "performance_labels"
        }

        public init(from decoder: Decoder) throws {
            let defaults = Evidence()
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.uiPaths = try container.decodeIfPresent([String].self, forKey: .uiPaths) ?? defaults.uiPaths
            self.performanceLabels = try container.decodeIfPresent([String].self, forKey: .performanceLabels) ?? defaults.performanceLabels
        }
    }

    public var sizeGuard: SizeGuard
    public var gates: Gates
    public var riskTiers: RiskTiers
    public var reviewer: Reviewer
    public var evidence: Evidence

    public init(sizeGuard: SizeGuard = SizeGuard(), gates: Gates = Gates(), riskTiers: RiskTiers = RiskTiers(), reviewer: Reviewer = Reviewer(), evidence: Evidence = Evidence()) {
        self.sizeGuard = sizeGuard
        self.gates = gates
        self.riskTiers = riskTiers
        self.reviewer = reviewer
        self.evidence = evidence
    }

    enum CodingKeys: String, CodingKey {
        case gates, reviewer, evidence
        case sizeGuard = "size_guard"
        case riskTiers = "risk_tiers"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.sizeGuard = try container.decodeIfPresent(SizeGuard.self, forKey: .sizeGuard) ?? SizeGuard()
        self.gates = try container.decodeIfPresent(Gates.self, forKey: .gates) ?? Gates()
        self.riskTiers = try container.decodeIfPresent(RiskTiers.self, forKey: .riskTiers) ?? RiskTiers()
        self.reviewer = try container.decodeIfPresent(Reviewer.self, forKey: .reviewer) ?? Reviewer()
        self.evidence = try container.decodeIfPresent(Evidence.self, forKey: .evidence) ?? Evidence()
    }

    public static func file(in repository: URL) -> URL {
        ProjectConfig.directory(in: repository).appending(path: fileName)
    }

    static func validate(_ policy: ReviewPolicy) -> [String] {
        var problems: [String] = []
        if policy.sizeGuard.maxLines < 1 || policy.sizeGuard.maxFiles < 1 {
            problems.append("size_guard: max_lines and max_files must be at least 1")
        }
        if !(0...1).contains(policy.reviewer.minConfidence) {
            problems.append("reviewer.min_confidence must be between 0 and 1")
        }
        return problems
    }
}
