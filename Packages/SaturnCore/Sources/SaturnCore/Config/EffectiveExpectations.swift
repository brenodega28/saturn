import Foundation

public struct EffectiveExpectations: Sendable, Hashable, Codable {
    public typealias Expectation = TestingExpectations.Expectation

    public enum Resolution: Sendable, Hashable {
        case kept
        case fallback(String)
        case dropped(reason: String)
    }

    public struct Entry: Sendable, Hashable, Codable {
        public var expectation: Expectation
        public var resolution: Resolution
        public var instruction: String?

        public init(_ expectation: Expectation, _ resolution: Resolution, instruction: String? = nil) {
            self.expectation = expectation
            self.resolution = resolution
            self.instruction = instruction
        }

        public var isDowngraded: Bool { resolution != .kept }

        public var summary: String {
            switch resolution {
            case .kept: expectation.title
            case .fallback(let fallback): "\(expectation.title) → \(fallback)"
            case .dropped(let reason): "\(expectation.title) dropped: \(reason)"
            }
        }

        enum CodingKeys: String, CodingKey {
            case expectation, status, detail, instruction
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            expectation = try container.decode(Expectation.self, forKey: .expectation)
            instruction = try container.decodeIfPresent(String.self, forKey: .instruction)
            let detail = try container.decodeIfPresent(String.self, forKey: .detail) ?? ""
            resolution = switch try container.decode(String.self, forKey: .status) {
            case "fallback": .fallback(detail)
            case "dropped": .dropped(reason: detail)
            default: .kept
            }
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(expectation, forKey: .expectation)
            switch resolution {
            case .kept:
                try container.encode("kept", forKey: .status)
            case .fallback(let fallback):
                try container.encode("fallback", forKey: .status)
                try container.encode(fallback, forKey: .detail)
            case .dropped(let reason):
                try container.encode("dropped", forKey: .status)
                try container.encode(reason, forKey: .detail)
            }
            try container.encodeIfPresent(instruction, forKey: .instruction)
        }
    }

    public var testing: TestingExpectations
    public var entries: [Entry]
    public var capabilitiesCheckedAt: Date?
    public var note: String?

    public init(testing: TestingExpectations, entries: [Entry], capabilitiesCheckedAt: Date? = nil, note: String? = nil) {
        self.testing = testing
        self.entries = entries
        self.capabilitiesCheckedAt = capabilitiesCheckedAt
        self.note = note
    }

    public static func unadapted(_ testing: TestingExpectations, note: String? = nil) -> EffectiveExpectations {
        EffectiveExpectations(testing: testing, entries: testing.expectations.map { Entry($0, .kept) }, note: note)
    }

    public static func resolve(testing: TestingExpectations, capabilities: HostCapabilities) -> EffectiveExpectations {
        EffectiveExpectations(
            testing: testing,
            entries: testing.expectations.map { resolve($0, on: capabilities) },
            capabilitiesCheckedAt: capabilities.checkedAt
        )
    }

    static func resolve(_ expectation: Expectation, on host: HostCapabilities) -> Entry {
        switch expectation {
        case .unit:
            return Entry(.unit, .kept)
        case .screenshots:
            if host.has(.display) { return Entry(.screenshots, .kept) }
            if host.has(.headlessBrowser) {
                return Entry(.screenshots, .fallback("headless-browser screenshots"), instruction: "This host has no display. For UI changes, take screenshots with a headless browser and attach them as `screenshot` evidence with `\(HandoffTool.attachEvidence.qualifiedName)`.")
            }
            return Entry(.screenshots, .fallback("recording or terminal log"), instruction: "This host has no display and no headless browser. For UI changes, attach a screen recording or the terminal/test log that shows the change as `recording` or `log` evidence with `\(HandoffTool.attachEvidence.qualifiedName)`.")
        case .useApp:
            if host.has(.display) { return Entry(.useApp, .kept) }
            if host.has(.headlessBrowser) {
                return Entry(.useApp, .fallback("headless browser or curl"), instruction: "This host has no display. Run the app headless: drive web UIs through a headless browser, and exercise servers by starting them and calling them with curl.")
            }
            return Entry(.useApp, .dropped(reason: "no display and no headless browser on this host"), instruction: "Don’t try to open the app’s UI. If the change is a server or CLI, start it and exercise it with curl or from the shell, and say what you ran.")
        case .integration:
            if host.has(.docker) { return Entry(.integration, .kept) }
            if host.has(.networkEgress) {
                return Entry(.integration, .fallback("services already on the host"), instruction: "Docker isn’t available here. Run integration tests against whatever real services already exist on the host or are reachable over the network, and say which ones you used.")
            }
            return Entry(.integration, .dropped(reason: "no docker and no network access on this host"), instruction: "Real dependencies can’t be started or reached here. Skip integration tests and say so in your report.")
        case .e2e:
            if host.has(.display) || host.has(.headlessBrowser) { return Entry(.e2e, .kept) }
            return Entry(.e2e, .fallback("CLI/API-level end-to-end tests"), instruction: "This host has no display and no headless browser. Test the user flow end to end through the CLI or API instead of a browser.")
        }
    }

    public var downgrades: [Entry] { entries.filter(\.isDowngraded) }

    public var isDowngraded: Bool { !downgrades.isEmpty }

    public func resolution(of expectation: Expectation) -> Resolution? {
        entries.first { $0.expectation == expectation }?.resolution
    }

    public var promptBlock: String {
        guard isDowngraded else { return testing.promptBlock }
        var lines = ["## Testing expectations"]
        let kept = entries.filter { !$0.isDowngraded }
        if !kept.isEmpty {
            lines.append("Every change must satisfy:")
            lines += kept.map { "- \($0.expectation.requirement)" }
        }
        lines.append("This host can’t meet every expectation, so Saturn adapted them:")
        lines += downgrades.map { "- \($0.summary). \($0.instruction ?? "")".trimmingCharacters(in: .whitespaces) }
        if let notes = testing.notes { lines.append(notes) }
        return lines.joined(separator: "\n")
    }

    public var qaGuide: String {
        guard isDowngraded else { return testing.qaGuide }
        return promptBlock + "\n\nVerify exactly these expectations: fail the check if one is missing, and don’t demand anything they don’t list. Accept the fallbacks above in place of the original expectations, and don’t fail the check for an expectation that was dropped. Don’t fail it only because no new test was added."
    }
}

extension TestingExpectations.Expectation {
    public var title: String {
        switch self {
        case .unit: "Unit tests"
        case .integration: "Integration tests"
        case .e2e: "End-to-end tests"
        case .screenshots: "Screenshots"
        case .useApp: "Using the app"
        }
    }
}
