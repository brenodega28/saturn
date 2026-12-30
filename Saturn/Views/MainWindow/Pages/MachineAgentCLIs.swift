import SaturnCore
import SaturnUI
import SwiftUI

enum MachinePageTab: String, CaseIterable, Identifiable {
    case overview = "Overview"
    case agents = "Agents"

    var id: String { rawValue }
}

struct MachineTabPicker: View {
    let selection: MachinePageTab
    let select: (MachinePageTab) -> Void
    @State private var picked: MachinePageTab

    init(selection: MachinePageTab, select: @escaping (MachinePageTab) -> Void) {
        self.selection = selection
        self.select = select
        _picked = State(initialValue: selection)
    }

    var body: some View {
        Picker("Section", selection: $picked) {
            ForEach(MachinePageTab.allCases) { Text($0.rawValue).tag($0) }
        }
        .onChange(of: picked) { _, tab in select(tab) }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(EdgeInsets(top: 12, leading: 40, bottom: 12, trailing: 40))
        .overlay(alignment: .bottom) { Rectangle().fill(Tokens.hair).frame(height: 1) }
    }
}

struct MachineAgentsTab: View {
    let state: MachinePageState
    let actions: MachinePageActions

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MachineSectionTitle(title: "Agent CLIs", count: state.agents.isEmpty ? nil : state.agents.count) {
                    Button("Check Again", action: actions.checkAgents)
                        .buttonStyle(SecondaryPillStyle())
                        .disabled(!state.isConnected)
                }
                if let problem = state.agentsProblem {
                    Text(problem)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Tokens.stuck)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("Problem: \(problem)")
                }
                if state.agents.isEmpty {
                    Text("No agent CLIs reported by this machine.")
                        .font(.system(size: 13))
                        .foregroundStyle(Tokens.text3)
                        .frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(state.agents.enumerated()), id: \.element.provider) { index, agent in
                            if index > 0 { Rectangle().fill(Tokens.hair).frame(height: 1) }
                            AgentCLIRow(agent: agent, isConnected: state.isConnected) { actions.updateAgent(agent.provider) }
                        }
                    }
                    .background(Tokens.raised, in: .rect(cornerRadius: 14, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Tokens.hair) }
                }
            }
            .padding(EdgeInsets(top: 24, leading: 40, bottom: 40, trailing: 40))
        }
    }
}

private struct AgentCLIRow: View {
    let agent: AgentCLI
    let isConnected: Bool
    let update: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            ProviderIcon(providerID: agent.modelProviderID, size: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(agent.name).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Tokens.text)
                Text(agent.versionText)
                    .font(Tokens.mono(12))
                    .foregroundStyle(agent.installedVersion == nil ? Tokens.text3 : Tokens.text2)
            }
            Spacer(minLength: 12)
            HStack(spacing: 6) {
                if agent.state == .updating || agent.state == .checking { ProgressView().controlSize(.mini) }
                Text(agent.statusText)
                    .font(.system(size: 12.5))
                    .foregroundStyle(statusColor)
                    .lineLimit(2)
                    .multilineTextAlignment(.trailing)
            }
            Button("Update", action: update)
                .buttonStyle(SecondaryPillStyle())
                .disabled(!agent.canUpdate || !isConnected)
        }
        .padding(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(agent.name), \(agent.versionText), \(agent.statusText)")
    }

    private var statusColor: Color {
        switch agent.state {
        case .failed: Tokens.stuck
        case .idle:
            if agent.updateAvailable { Tokens.caution } else { agent.latestVersion == nil ? Tokens.text3 : Tokens.done }
        case .checking, .updating: Tokens.text2
        }
    }
}
