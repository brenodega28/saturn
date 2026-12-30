import AppKit
import SaturnCore
import SaturnUI
import SwiftUI

struct MachinePageState {
    var detail: MachineDetail
    var topApps: [MachineApp]?
    var fixing: MachineFixID?
    var canRunDiagnostics: Bool
    var diagnosticsButtonTitle: String
    var isConnected: Bool
    var problem: String?
    var daemonUpdate = DaemonUpdateState()
    var now: Date = .now
    var tab: MachinePageTab = .overview
    var agents: [AgentCLI] = []
    var agentsProblem: String?
}

struct MachinePageActions {
    var terminal: () -> Void = {}
    var disconnect: () -> Void = {}
    var reconnect: () -> Void = {}
    var remove: () -> Void = {}
    var runDiagnostics: () -> Void = {}
    var fix: (MachineFixID) -> Void = { _ in }
    var copyReport: () -> Void = {}
    var openProject: (Int64) -> Void = { _ in }
    var addProject: () -> Void = {}
    var askDaemonUpdate: () -> Void = {}
    var confirmDaemonUpdate: () -> Void = {}
    var cancelDaemonUpdate: () -> Void = {}
    var selectTab: (MachinePageTab) -> Void = { _ in }
    var checkAgents: () -> Void = {}
    var updateAgent: (AgentCLI.Provider) -> Void = { _ in }
}

struct MachinePage: View {
    @Environment(AppModel.self) private var model
    @Environment(DaemonWorkspace.self) private var workspace
    @State private var isConfirmingUpdate = false
    @State private var tab: MachinePageTab = .overview
    let close: () -> Void

    var body: some View {
        let machine = workspace.machine
        Group {
            if let detail = machine.shown {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    MachinePageView(state: state(machine, detail: detail, now: context.date), actions: actions(machine))
                }
            } else if let problem = machine.problem {
                EmptyState("Couldn’t load \(workspace.machineName)", message: problem) {
                    Button("Try Again") { Task { await machine.refresh() } }.buttonStyle(SecondaryPillStyle())
                    Button("Close Tab", action: close).buttonStyle(SecondaryPillStyle())
                }
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: workspace.isConnected) { await machine.watch() }
        .task(id: AgentsLoadKey(tab: tab, isConnected: workspace.isConnected)) {
            guard tab == .agents, workspace.isConnected else { return }
            await workspace.agentCLIs.load()
        }
    }

    private struct AgentsLoadKey: Hashable {
        let tab: MachinePageTab
        let isConnected: Bool
    }

    private func state(_ machine: MachinePageModel, detail: MachineDetail, now: Date) -> MachinePageState {
        MachinePageState(
            detail: detail, topApps: machine.topApps, fixing: machine.isFixing, canRunDiagnostics: machine.canRunDiagnostics,
            diagnosticsButtonTitle: machine.diagnosticsButtonTitle, isConnected: machine.isConnected, problem: machine.problem,
            daemonUpdate: DaemonUpdateState(
                isUpdating: model.isUpdatingDaemon(workspace), isConfirming: isConfirmingUpdate,
                runningTasks: workspace.live.activeRunCount, problem: model.daemonUpdateProblems[workspace.id]
            ),
            now: now, tab: tab, agents: workspace.agentCLIs.agents, agentsProblem: workspace.agentCLIs.problem
        )
    }

    private func actions(_ machine: MachinePageModel) -> MachinePageActions {
        MachinePageActions(
            terminal: { workspace.openMachineTerminal() },
            disconnect: { workspace.disconnectMachine() },
            reconnect: { workspace.reconnectMachine() },
            remove: { workspace.removeMachine() },
            runDiagnostics: { Task { await machine.runDiagnostics() } },
            fix: { id in Task { await machine.fix(id) } },
            copyReport: {
                Task {
                    guard let text = await machine.report() else { return }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
            },
            openProject: { workspace.openProjectPage($0) },
            addProject: { workspace.addProjectHere() },
            askDaemonUpdate: { isConfirmingUpdate = true },
            confirmDaemonUpdate: {
                isConfirmingUpdate = false
                Task { await model.updateDaemon(workspace) }
            },
            cancelDaemonUpdate: { isConfirmingUpdate = false },
            selectTab: { tab = $0 },
            checkAgents: { Task { await workspace.agentCLIs.check() } },
            updateAgent: { provider in Task { await workspace.agentCLIs.update(provider) } }
        )
    }
}

struct MachinePageView: View {
    let state: MachinePageState
    var actions = MachinePageActions()

    private var detail: MachineDetail { state.detail }

    var body: some View {
        VStack(spacing: 0) {
            MachineHeader(state: state, actions: actions)
            if let problem = state.daemonUpdate.problem {
                DaemonUpdateProblem(message: problem)
            }
            MachineTabPicker(selection: state.tab, select: actions.selectTab)
            switch state.tab {
            case .overview: overview
            case .agents: MachineAgentsTab(state: state, actions: actions)
            }
        }
        .background(Tokens.window)
        .overlay {
            if state.daemonUpdate.isConfirming {
                DaemonUpdateConfirmation(
                    machine: detail.name, runningTasks: state.daemonUpdate.runningTasks,
                    confirm: actions.confirmDaemonUpdate, cancel: actions.cancelDaemonUpdate
                )
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Machine \(detail.name)")
    }

    private var overview: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 26) {
                    ResourceCards(cards: detail.resources)
                    MachineProjectsTable(projects: detail.projects, open: actions.openProject, add: actions.addProject)
                    RunningNowList(agents: detail.agents, now: state.now)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 22) {
                    DiagnosticsCard(state: state, actions: actions)
                    InstalledToolsList(tools: detail.tools)
                }
                .frame(width: 340)
            }
            .padding(EdgeInsets(top: 24, leading: 40, bottom: 40, trailing: 40))
        }
    }
}

extension MachineDetail.Kind {
    var systemImage: String {
        switch self {
        case .laptop: "laptopcomputer"
        case .desktop: "desktopcomputer"
        case .server: "server.rack"
        }
    }
}

extension MachineDetail.Level {
    var color: Color {
        switch self {
        case .green: Tokens.done
        case .amber: Tokens.caution
        case .red: Tokens.stuck
        case .offline: Tokens.text3
        }
    }

    var background: Color {
        switch self {
        case .green: Tokens.doneBackground
        case .amber: Tokens.cautionBackground
        case .red: Tokens.stuckBackground
        case .offline: Tokens.fill
        }
    }
}

private struct MachineHeader: View {
    let state: MachinePageState
    let actions: MachinePageActions

    private var detail: MachineDetail { state.detail }

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: detail.kind.systemImage)
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(Tokens.accent)
                .frame(width: 56, height: 56)
                .background(Tokens.raised, in: .rect(cornerRadius: 16, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Tokens.hair2) }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Text(detail.name)
                        .font(.system(size: 24, weight: .semibold))
                        .tracking(-0.3)
                        .foregroundStyle(Tokens.text)
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                    MachineStatusPill(status: detail.status)
                }
                FactsRow(facts: detail.facts)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                CircleIconButton(symbol: "terminal", label: "Open a terminal on \(detail.name)", action: actions.terminal)
                    .disabled(!state.isConnected)
                UpdateDaemonButton(state: state.daemonUpdate, machine: detail.name, action: actions.askDaemonUpdate)
                moreMenu
                runButton
            }
        }
        .padding(EdgeInsets(top: 24, leading: 40, bottom: 20, trailing: 40))
        .overlay(alignment: .bottom) { Rectangle().fill(Tokens.hair).frame(height: 1) }
    }

    private var moreMenu: some View {
        Menu {
            if state.isConnected {
                Button("Disconnect", action: actions.disconnect).disabled(!detail.isRemovable)
            } else {
                Button("Connect", action: actions.reconnect).disabled(!detail.isRemovable)
            }
            if detail.isRemovable {
                Divider()
                Button("Remove Machine", role: .destructive, action: actions.remove)
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Tokens.text)
                .frame(width: 32, height: 32)
                .overlay { Circle().stroke(Tokens.hair2) }
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More")
        .accessibilityLabel("More for \(detail.name)")
    }

    private var runButton: some View {
        Button(action: actions.runDiagnostics) {
            HStack(spacing: 7) {
                if state.detail.diagnostics?.isRunning == true {
                    ProgressView().controlSize(.mini).tint(Tokens.primaryForeground)
                } else {
                    Image(systemName: "waveform.path.ecg").font(.system(size: 13, weight: .semibold))
                }
                Text(state.diagnosticsButtonTitle)
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Tokens.primaryForeground)
            .padding(.horizontal, 16)
            .frame(height: 32)
            .background(Tokens.primaryBackground, in: Capsule())
            .opacity(state.canRunDiagnostics || state.detail.diagnostics?.isRunning == true ? 1 : 0.45)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!state.canRunDiagnostics && state.detail.diagnostics?.isRunning != true)
        .help(state.isConnected ? "Run 9 read-only checks on this machine" : "Diagnostics need the machine to be online")
    }
}

private struct MachineStatusPill: View {
    let status: MachineDetail.Status

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(status.level.color).frame(width: 7, height: 7)
            Text(status.text)
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(status.level.color)
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(status.level.background, in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Status \(status.text)")
    }
}

private struct FactsRow: View {
    let facts: [MachineFact]

    var body: some View {
        FlowLayout(spacing: 14) {
            ForEach(facts) { fact in
                HStack(spacing: 6) {
                    Text(fact.label).foregroundStyle(Tokens.text3)
                    Text(fact.value)
                        .font(fact.isMono ? Tokens.mono(12) : .system(size: 12.5))
                        .foregroundStyle(Tokens.text)
                        .lineLimit(1)
                    if let tag = fact.tag { FactTag(text: tag) }
                }
                .fixedSize()
                .accessibilityElement(children: .combine)
            }
        }
        .font(.system(size: 12.5))
    }
}

private struct CircleIconButton: View {
    let symbol: String
    let label: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13))
                .foregroundStyle(Tokens.text)
                .frame(width: 32, height: 32)
                .background(isHovered ? Tokens.hover : .clear, in: Circle())
                .overlay { Circle().stroke(Tokens.hair2) }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("Terminal")
        .accessibilityLabel(label)
    }
}

private struct ResourceCards: View {
    let cards: [ResourceCard]

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(cards) { card in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(card.title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Tokens.text2)
                        Spacer(minLength: 4)
                        Text(card.value)
                            .font(.system(size: 22, weight: .semibold))
                            .tracking(-0.4)
                            .foregroundStyle(MeterBar.color(card.level, normal: Tokens.text))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    SparklineBars(bars: card.bars, level: card.level)
                    Text(card.subline)
                        .font(.system(size: 12))
                        .foregroundStyle(Tokens.text2)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Tokens.raised, in: .rect(cornerRadius: 14, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Tokens.hair) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(card.title) \(card.value), \(card.subline)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Resources")
    }
}

private struct SparklineBars: View {
    let bars: [Double]
    let level: MeterLevel

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(Array(bars.enumerated()), id: \.offset) { index, value in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(index == bars.count - 1 ? MeterBar.color(level, normal: Tokens.accent) : Tokens.fill2)
                    .frame(maxWidth: .infinity)
                    .frame(height: 34 * (0.18 + value / 100 * 0.8))
            }
        }
        .frame(height: 34, alignment: .bottom)
        .accessibilityHidden(true)
    }
}

struct MachineSectionTitle<Accessory: View>: View {
    let title: String
    let count: Int?
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Tokens.text2)
            if let count { Text("\(count)").font(.system(size: 13)).foregroundStyle(Tokens.text3) }
            Spacer()
            accessory
        }
        .accessibilityAddTraits(.isHeader)
    }
}


struct MachineTerminalPage: View {
    @Environment(AppModel.self) private var model
    @Environment(DaemonWorkspace.self) private var workspace
    let pageID: UUID

    var body: some View {
        let session = model.terminals.session(for: pageID, launch: workspace.machineTerminalLaunch)
        VStack(spacing: 0) {
            PageHeader {
                Image(systemName: workspace.systemImage).font(.system(size: 12)).accessibilityHidden(true)
                Text(workspace.machineName).font(Tokens.mono(12.5)).foregroundStyle(Tokens.text)
                Spacer(minLength: 8)
                Text(verbatim: "\(session.launch.shellName) · \(session.columns)×\(session.rows)")
            }
            TerminalSurface(session: session)
                .padding(EdgeInsets(top: 10, leading: 14, bottom: 6, trailing: 6))
                .background(Tokens.code)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Terminal on \(workspace.machineName)")
    }
}
