import SaturnCore

struct PlanOptions: Hashable, Sendable {
    var mode: PlanMode = .spec
    var grill: GrillLevel = .standard

    init(mode: PlanMode = .spec, grill: GrillLevel = .standard) {
        self.mode = mode
        self.grill = grill
    }

    init(_ chat: Chat) {
        self.init(mode: chat.planMode ?? .spec, grill: chat.grillLevel ?? .standard)
    }
}

extension Chat {
    var showsPlanOptions: Bool { isMainChat }
}
