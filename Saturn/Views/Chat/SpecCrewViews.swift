import SaturnCore
import SaturnUI
import SwiftUI

enum SpecCrewPicker: Hashable {
    case agent(Int)
    case model(Int)

    var index: Int {
        switch self {
        case .agent(let index), .model(let index): index
        }
    }
}

enum SpecCrewFace {
    static func kind(role: String, agentKind: AgentKind) -> RobotFace.Kind {
        if agentKind == .checker { return .review }
        let fixed = RobotFace.Kind(icon: role)
        if fixed != .cli { return fixed }
        let palette: [RobotFace.Kind] = [.frontend, .backend, .cli]
        return palette[abs(role.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }) % palette.count]
    }
}

struct ModelTierBars: View {
    let tier: ModelTier
    var size: CGFloat = 14

    private static let bars: [CGRect] = [
        CGRect(x: 1, y: 8, width: 3, height: 5),
        CGRect(x: 5.5, y: 5, width: 3, height: 8),
        CGRect(x: 10, y: 2, width: 3, height: 11),
    ]

    var body: some View {
        Canvas { context, canvas in
            let scale = canvas.width / 14
            for (offset, bar) in Self.bars.enumerated() {
                let rect = CGRect(x: bar.minX * scale, y: bar.minY * scale, width: bar.width * scale, height: bar.height * scale)
                context.fill(Path(roundedRect: rect, cornerRadius: scale), with: .color(offset < tier.rawValue ? Tokens.accent : Tokens.fill2))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct LeadPickTag: View {
    var body: some View {
        Text("Lead’s pick")
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(Tokens.accent)
            .padding(.horizontal, 6)
            .frame(height: 17)
            .background(Tokens.selection, in: Capsule())
    }
}

struct ChangedDot: View {
    let help: String

    var body: some View {
        Circle().fill(Tokens.accent).frame(width: 6, height: 6)
            .help(help)
            .accessibilityLabel(help)
    }
}

struct SpecCrewTable: View {
    let input: SpecCrewInput
    let phase: CardPhase
    let onPickAgent: (SpecCrewRow, AgentProfile) -> Void
    let onPickModel: (SpecCrewRow, ModelTier) -> Void
    @State private var picker: SpecCrewPicker?

    init(
        input: SpecCrewInput, phase: CardPhase, initialPicker: SpecCrewPicker? = nil,
        onPickAgent: @escaping (SpecCrewRow, AgentProfile) -> Void, onPickModel: @escaping (SpecCrewRow, ModelTier) -> Void
    ) {
        self.input = input
        self.phase = phase
        self.onPickAgent = onPickAgent
        self.onPickModel = onPickModel
        _picker = State(initialValue: initialPicker)
    }

    private var isEditable: Bool { phase.isWaiting }

    var body: some View {
        VStack(spacing: 0) {
            header
            ForEach(input.rows) { row in
                crewRow(row)
                    .zIndex(picker?.index == row.index ? 1 : 0)
            }
            summaryRow
        }
        .overlay(alignment: .top) { Tokens.hair.frame(height: 1) }
        .onChange(of: isEditable) { _, editable in
            if !editable { picker = nil }
        }
        .onExitCommand { picker = nil }
        .accessibilityLabel("Crew and models")
    }

    private var header: some View {
        HStack(spacing: 0) {
            Text("Agents").frame(maxWidth: .infinity, alignment: .leading)
            Text("Model").frame(width: 140, alignment: .leading)
            Text("Access").frame(width: 130, alignment: .leading)
        }
        .font(.system(size: 11.5, weight: .semibold))
        .foregroundStyle(Tokens.text3)
        .padding(.horizontal, 18)
        .frame(height: 32)
    }

    private func crewRow(_ row: SpecCrewRow) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                agentCell(row).frame(maxWidth: .infinity, alignment: .leading)
                modelCell(row).frame(width: 140, alignment: .leading)
                accessCell(row).frame(width: 130, alignment: .leading)
            }
            .frame(minHeight: 40)
            if let why = whyText(row) {
                Text(why)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Tokens.text3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 32)
                    .padding(.bottom, 6)
            }
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 18)
        .frame(minHeight: 46, alignment: .top)
        .background(picker?.index == row.index ? Tokens.accent.opacity(0.04) : .clear)
        .overlay(alignment: .top) { Tokens.hair.frame(height: 1) }
    }

    private func whyText(_ row: SpecCrewRow) -> String? {
        let prefix = row.isChanged ? "You changed the Lead’s pick (\(row.name) · \(row.tier.title)). " : ""
        let text = prefix + (row.reason ?? "")
        return text.isEmpty ? nil : text
    }

    private func agentCell(_ row: SpecCrewRow) -> some View {
        let isOpen = picker == .agent(row.index)
        return Button {
            picker = isOpen ? nil : .agent(row.index)
        } label: {
            HStack(spacing: 8) {
                RobotFace(kind: SpecCrewFace.kind(role: row.role, agentKind: row.kind), size: 24)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(row.name).font(.system(size: 13.5, weight: .bold)).foregroundStyle(Tokens.text).lineLimit(1)
                        if row.isAgentChanged { ChangedDot(help: SpecCrewSummary.changedHelp(row, agents: input.agents)) }
                    }
                    Text("\(row.kind == .builder ? "developer" : "reviewer") · \(row.slot)")
                        .font(.system(size: 12)).foregroundStyle(Tokens.text3).lineLimit(1)
                }
                if isEditable {
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Tokens.text3)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(isOpen ? Tokens.selection : .clear, in: .rect(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(isOpen ? Tokens.accent.opacity(0.5) : .clear))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!isEditable)
        .overlay(alignment: .topLeading) {
            if isOpen {
                AgentPickerPanel(row: row, options: SpecCrewSlots.options(for: row, agents: input.agents)) { agent in
                    picker = nil
                    onPickAgent(row, agent)
                }
                .offset(y: 46)
            }
        }
        .accessibilityLabel("\(row.slot): \(row.name)")
    }

    private func modelCell(_ row: SpecCrewRow) -> some View {
        let isOpen = picker == .model(row.index)
        return Button {
            picker = isOpen ? nil : .model(row.index)
        } label: {
            HStack(spacing: 6) {
                ModelTierBars(tier: row.tier)
                Text(row.tier.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Tokens.text)
                if row.isModelChanged { ChangedDot(help: SpecCrewSummary.changedHelp(row, agents: input.agents)) }
                if isEditable {
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Tokens.text3)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(isEditable ? Tokens.fill : .clear, in: Capsule())
            .overlay(Capsule().strokeBorder(isEditable ? .clear : Tokens.hair))
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .disabled(!isEditable)
        .overlay(alignment: .topLeading) {
            if isOpen {
                ModelPickerPanel(row: row) { tier in
                    picker = nil
                    onPickModel(row, tier)
                }
                .offset(y: 34)
            }
        }
        .accessibilityLabel("\(row.name) model: \(row.tier.title)")
    }

    private func accessCell(_ row: SpecCrewRow) -> some View {
        Label(row.access.title, systemImage: row.access.symbol)
            .font(.system(size: 12.5))
            .foregroundStyle(Tokens.text2)
            .lineLimit(1)
    }

    private var summaryRow: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            Text(SpecCrewSummary.changeNote(input.rows))
                .font(.system(size: 12))
                .foregroundStyle(SpecCrewSummary.changeCount(input.rows) > 0 ? Tokens.accent : Tokens.text3)
        }
        .padding(.horizontal, 18)
        .frame(height: 36)
        .overlay(alignment: .top) { Tokens.hair.frame(height: 1) }
    }
}

private struct PickerChrome<Content: View>: View {
    let width: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        content
            .frame(width: width, alignment: .leading)
            .background(Tokens.menu, in: .rect(cornerRadius: Tokens.Radius.popover, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.popover, style: .continuous).strokeBorder(Tokens.hair2))
            .shadow(color: Tokens.shadow, radius: 18, y: 8)
    }
}

struct AgentPickerPanel: View {
    let row: SpecCrewRow
    let options: [AgentProfile]
    let onPick: (AgentProfile) -> Void
    @State private var query = ""

    private var filtered: [AgentProfile] {
        let text = query.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? options : options.filter { $0.name.localizedCaseInsensitiveContains(text) || $0.description.localizedCaseInsensitiveContains(text) }
    }

    var body: some View {
        PickerChrome(width: 300) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Who does this: \(row.slot)").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Tokens.text)
                    if let reason = row.reason {
                        Text(reason).font(.system(size: 11.5)).foregroundStyle(Tokens.text3).lineLimit(2)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 8)
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Tokens.text3)
                    TextField("Search agents", text: $query).textFieldStyle(.plain).font(.system(size: 12.5))
                }
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(Tokens.fill, in: .rect(cornerRadius: 8, style: .continuous))
                .padding(.horizontal, 8)
                VStack(spacing: 0) {
                    ForEach(filtered) { agent in
                        optionRow(agent)
                    }
                    if filtered.isEmpty {
                        Text("No agents match").font(.system(size: 12)).foregroundStyle(Tokens.text3).padding(12)
                    }
                }
                .padding(.vertical, 6)
            }
        }
    }

    private func optionRow(_ agent: AgentProfile) -> some View {
        let isSelected = agent.id == row.role
        return Button { onPick(agent) } label: {
            HStack(spacing: 10) {
                RobotFace(kind: SpecCrewFace.kind(role: agent.id, agentKind: agent.kind), size: 26)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(agent.name).font(.system(size: 13, weight: .medium)).foregroundStyle(Tokens.text)
                        if agent.id == row.leadPickRole { LeadPickTag() }
                    }
                    HStack(spacing: 6) {
                        Text("\(agent.kind == .builder ? "developer" : "reviewer") · \(agent.kind == .builder ? SpecCrewAccess.ownWorktree.title : SpecCrewAccess.readsOthers.title)")
                            .font(.system(size: 11.5)).foregroundStyle(Tokens.text3)
                        ModelTierBars(tier: ModelTier(model: agent.model), size: 11)
                        Text(ModelTier(model: agent.model).title).font(.system(size: 11.5)).foregroundStyle(Tokens.text2)
                    }
                }
                Spacer(minLength: 0)
                if isSelected { Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Tokens.accent) }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(minHeight: 44)
            .background(isSelected ? Tokens.selection : .clear)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

struct ModelPickerPanel: View {
    let row: SpecCrewRow
    let onPick: (ModelTier) -> Void

    var body: some View {
        PickerChrome(width: 268) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(spacing: 0) {
                    ForEach(ModelTier.pickable, id: \.self) { tier in
                        optionRow(tier)
                    }
                }
                .padding(.vertical, 6)
                Text("\(row.name) usually runs on \(ModelTier(model: row.leadPickModel).title). Your pick applies to this task only.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Tokens.text3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .top) { Tokens.hair.frame(height: 1) }
            }
        }
    }

    private func optionRow(_ tier: ModelTier) -> some View {
        let isSelected = tier == row.tier
        return Button { onPick(tier) } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    ModelTierBars(tier: tier)
                    Text(tier.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Tokens.text)
                    if tier == ModelTier(model: row.leadPickModel) { LeadPickTag() }
                    Spacer(minLength: 0)
                    Text(tier.priceMark).font(Tokens.mono(11.5)).foregroundStyle(Tokens.text3)
                    if isSelected { Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Tokens.accent) }
                }
                Text(tier.blurb).font(.system(size: 11.5)).foregroundStyle(Tokens.text2).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? Tokens.selection : .clear)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
