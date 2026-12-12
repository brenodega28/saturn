import SaturnCore

// Local plumbing until SaturnCore's PlanMode, GrillLevel and Chat.planMode/grillLevel land;
// then storedOptions(of:) should read them from the chat record.
enum PlanModeOption: String, Codable, CaseIterable, Sendable {
    case spec, vibe

    var title: String {
        switch self {
        case .spec: "Spec"
        case .vibe: "Vibe"
        }
    }
}

enum GrillLevelOption: String, Codable, CaseIterable, Sendable {
    case low, standard = "default", high

    var title: String {
        switch self {
        case .low: "Grill: Low"
        case .standard: "Grill: Default"
        case .high: "Grill: High"
        }
    }
}

struct PlanOptions: Hashable, Sendable {
    var mode: PlanModeOption = .spec
    var grill: GrillLevelOption = .standard

    var isDefault: Bool { self == PlanOptions() }
}

struct SetPlanOptionsCommand: DaemonCommand {
    static let name = "chat.setPlanOptions"
    var chatID: Int64
    var planMode: PlanModeOption?
    var grillLevel: GrillLevelOption?
}

extension Chat {
    var showsPlanOptions: Bool { isMainChat }

    var storedPlanOptions: PlanOptions? { nil }
}
