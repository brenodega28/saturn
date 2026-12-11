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
    var now: Date = .now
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
}

struct MachinePage: View {
    @Environment(DaemonWorkspace.self) private var workspace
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
    }

    private func state(_ machine: MachinePageModel, detail: MachineDetail, now: Date) -> MachinePageState {
        MachinePageState(
            detail: detail, topApps: machine.topApps, fixing: machine.isFixing, canRunDiagnostics: machine.canRunDiagnostics,
            diagnosticsButtonTitle: machine.diagnosticsButtonTitle, isConnected: machine.isConnected, problem: machine.problem, now: now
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
            addProject: { workspace.addProjectHere() }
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
        .background(Tokens.window)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Machine \(detail.name)")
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
        HStack(spacing: 14) {
            ForEach(facts) { fact in
                HStack(spacing: 6) {
                    Text(fact.label).foregroundStyle(Tokens.text3)
                    Text(fact.value)
                        .font(fact.isMono ? Tokens.mono(12) : .system(size: 12.5))
                        .foregroundStyle(Tokens.text)
                        .lineLimit(1)
                }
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

private struct SectionTitle<Accessory: View>: View {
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

private struct MachineProjectsTable: View {
    let projects: [MachineProject]
    let open: (Int64) -> Void
    let add: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: "Projects on this machine", count: projects.count) {
                Button(action: add) {
                    Label("Add a project here", systemImage: "plus")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Tokens.link)
                }
                .buttonStyle(.plain)
            }
            VStack(spacing: 0) {
                header
                if projects.isEmpty {
                    Text("No projects on this machine yet.")
                        .font(.system(size: 13))
                        .foregroundStyle(Tokens.text2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                }
                ForEach(projects) { project in
                    MachineProjectRow(project: project) { open(project.id) }
                        .overlay(alignment: .top) { Rectangle().fill(Tokens.hair).frame(height: 1) }
                }
            }
            .background(Tokens.raised, in: .rect(cornerRadius: 14, style: .continuous))
            .clipShape(.rect(cornerRadius: 14, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Tokens.hair) }
        }
    }

    private var header: some View {
        ProjectColumns {
            Text("Project")
        } branch: {
            Text("Branch")
        } chats: {
            Text("Chats")
        } workers: {
            Text("Workers")
        } disk: {
            Text("On disk")
        } action: {
            EmptyView()
        }
        .font(.system(size: 11.5, weight: .semibold))
        .foregroundStyle(Tokens.text3)
        .frame(height: 34)
    }
}

private struct ProjectColumns<Project: View, Branch: View, Chats: View, Workers: View, Disk: View, Action: View>: View {
    @ViewBuilder var project: Project
    @ViewBuilder var branch: Branch
    @ViewBuilder var chats: Chats
    @ViewBuilder var workers: Workers
    @ViewBuilder var disk: Disk
    @ViewBuilder var action: Action

    var body: some View {
        HStack(spacing: 12) {
            project.frame(maxWidth: .infinity, alignment: .leading)
            branch.frame(width: 150, alignment: .leading)
            chats.frame(width: 110, alignment: .leading)
            workers.frame(width: 110, alignment: .leading)
            disk.frame(width: 80, alignment: .trailing)
            action.frame(width: 64, alignment: .trailing)
        }
        .padding(.horizontal, 16)
    }
}

private struct MachineProjectRow: View {
    let project: MachineProject
    let open: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: open) {
            ProjectColumns {
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(ProjectTile.gradient(for: project.name))
                        .frame(width: 32, height: 32)
                        .overlay { Text(project.letter).font(.system(size: 14, weight: .bold)).foregroundStyle(.white) }
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(project.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(Tokens.text)
                        Text((project.path as NSString).abbreviatingWithTildeInPath)
                            .font(Tokens.mono(11.5))
                            .foregroundStyle(Tokens.text2)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            } branch: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.branch").font(.system(size: 11)).accessibilityHidden(true)
                    Text(project.branch.isEmpty ? "—" : project.branch).font(Tokens.mono(12)).lineLimit(1).truncationMode(.middle)
                }
                .foregroundStyle(Tokens.text2)
            } chats: {
                HStack(spacing: 6) {
                    ForEach(Array(project.chats.prefix(4).enumerated()), id: \.offset) { _, chat in
                        Circle().fill(ChatStage(rawValue: chat.stage)?.color ?? Tokens.idle).frame(width: 7, height: 7)
                    }
                    Text(project.chatsText)
                        .foregroundStyle(project.chats.first.flatMap { ChatStage(rawValue: $0.stage)?.color } ?? Tokens.text3)
                        .lineLimit(1)
                }
                .font(.system(size: 12.5))
            } workers: {
                HStack(spacing: 4) {
                    ForEach(Array(project.workers.prefix(3).enumerated()), id: \.offset) { _, worker in
                        RobotFace(kind: RobotFace.Kind(icon: worker.role), size: 18)
                    }
                    Text(project.workersText).lineLimit(1)
                }
                .font(.system(size: 12.5))
                .foregroundStyle(Tokens.text2)
            } disk: {
                Text(project.diskBytes > 0 ? MachineFormat.bytes(project.diskBytes) : "—")
                    .font(Tokens.mono(12))
                    .foregroundStyle(Tokens.text2)
            } action: {
                Text("Open")
                    .font(.system(size: 12))
                    .foregroundStyle(Tokens.text)
                    .padding(.horizontal, 11)
                    .frame(height: 28)
                    .overlay { Capsule().stroke(Tokens.hair2) }
            }
            .padding(.vertical, 8)
            .frame(minHeight: 60)
            .background(isHovered ? Tokens.hover : .clear)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(project.name), \(project.chatsText), \(project.workersText)")
        .accessibilityHint("Opens the project page")
    }
}

private struct RunningNowList: View {
    let agents: [MachineAgent]
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: "Running now", count: agents.count) { EmptyView() }
            VStack(spacing: 0) {
                if agents.isEmpty {
                    Text("Nothing running on this machine right now.")
                        .font(.system(size: 13))
                        .foregroundStyle(Tokens.text2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                }
                ForEach(Array(agents.enumerated()), id: \.element.id) { index, agent in
                    row(agent)
                        .overlay(alignment: .top) { if index > 0 { Rectangle().fill(Tokens.hair).frame(height: 1) } }
                }
            }
            .background(Tokens.raised, in: .rect(cornerRadius: 14, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Tokens.hair) }
        }
    }

    private func row(_ agent: MachineAgent) -> some View {
        HStack(spacing: 12) {
            RobotFace(kind: RobotFace.Kind(icon: agent.role), size: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(agent.name) · \(agent.project)").font(.system(size: 13.5)).foregroundStyle(Tokens.text)
                Text(agent.activity).font(.system(size: 12)).foregroundStyle(Tokens.text2).lineLimit(1).truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(agent.cpuText).font(Tokens.mono(12)).foregroundStyle(Tokens.text2).frame(width: 70, alignment: .trailing)
            Text(agent.memoryText).font(Tokens.mono(12)).foregroundStyle(Tokens.text2).frame(width: 80, alignment: .trailing)
            Text(agent.runningFor(now: now)).font(.system(size: 12)).foregroundStyle(Tokens.text3).frame(width: 64, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .frame(minHeight: 48)
        .accessibilityElement(children: .combine)
    }
}

private struct DiagnosticsCard: View {
    let state: MachinePageState
    let actions: MachinePageActions

    private var report: DiagnosticsReport {
        state.detail.diagnostics ?? MachineDiagnostics.pending(startedAt: state.now).with(state: .done)
    }

    private var hasRun: Bool { state.detail.diagnostics != nil }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("Diagnostics").font(.system(size: 14, weight: .semibold)).foregroundStyle(Tokens.text).accessibilityAddTraits(.isHeader)
                Spacer()
                Text(summary).font(.system(size: 12)).foregroundStyle(summaryColor).lineLimit(1)
            }
            .padding(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
            .overlay(alignment: .bottom) { Rectangle().fill(Tokens.hair).frame(height: 1) }
            if report.isRunning { progress }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(report.checks) { check in
                    DiagnosticRow(check: hasRun ? check : check.with(state: .waiting), state: state, fix: actions.fix)
                }
            }
            .padding(.vertical, 6)
            HStack(spacing: 8) {
                Text(footer).font(.system(size: 12)).foregroundStyle(Tokens.text3).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Copy report", action: actions.copyReport)
                    .buttonStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Tokens.link)
            }
            .padding(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
            .background(Tokens.side)
            .overlay(alignment: .top) { Rectangle().fill(Tokens.hair).frame(height: 1) }
        }
        .background(Tokens.raised, in: .rect(cornerRadius: 14, style: .continuous))
        .clipShape(.rect(cornerRadius: 14, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Tokens.hair) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Diagnostics")
    }

    private var summary: String {
        guard let diagnostics = state.detail.diagnostics else { return "Never run" }
        if diagnostics.isRunning { return "Running…" }
        return state.now.timeIntervalSince(diagnostics.startedAt) < 600 ? diagnostics.outcome : diagnostics.lastRunText(now: state.now)
    }

    private var summaryColor: Color {
        guard let diagnostics = state.detail.diagnostics else { return Tokens.text3 }
        if diagnostics.isRunning { return Tokens.accent }
        return diagnostics.attentionCount > 0 ? Tokens.caution : Tokens.done
    }

    private var footer: String {
        guard let diagnostics = state.detail.diagnostics, diagnostics.state == .done else { return DiagnosticsReport.idleFooter }
        return diagnostics.footer(now: state.now)
    }

    private var progress: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(report.checkingText)
                Spacer()
                Text(report.progressText).font(Tokens.mono(12))
            }
            .font(.system(size: 12))
            .foregroundStyle(Tokens.text2)
            GeometryReader { geometry in
                Capsule().fill(Tokens.fill)
                    .overlay(alignment: .leading) {
                        Capsule().fill(Tokens.accent).frame(width: geometry.size.width * report.progress)
                    }
            }
            .frame(height: 4)
            .accessibilityElement()
            .accessibilityLabel("Progress")
            .accessibilityValue(report.progressText)
        }
        .padding(EdgeInsets(top: 12, leading: 16, bottom: 4, trailing: 16))
    }
}

private struct DiagnosticRow: View {
    let check: DiagnosticCheck
    let state: MachinePageState
    let fix: (MachineFixID) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            icon.frame(width: 18, height: 18).padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(check.name)
                        .font(.system(size: 13))
                        .foregroundStyle(check.state == .waiting ? Tokens.text3 : Tokens.text)
                        .lineLimit(1)
                        .fixedSize()
                    Spacer(minLength: 4)
                    Text(resultText).font(Tokens.mono(11.5)).foregroundStyle(Tokens.text3).lineLimit(1).truncationMode(.middle)
                }
                if check.needsAttention, let note = check.note {
                    Text(note)
                        .font(.system(size: 12))
                        .lineSpacing(2)
                        .foregroundStyle(Tokens.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if check.needsAttention, let action = check.fix {
                    Button { fix(action.id) } label: {
                        HStack(spacing: 6) {
                            if state.fixing == action.id { ProgressView().controlSize(.mini) }
                            Text(action.title)
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(Tokens.text)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .overlay { Capsule().stroke(Tokens.hair2) }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(state.fixing != nil || !state.isConnected)
                    .padding(.top, 4)
                }
                if action == .showTopApps, let apps = state.topApps {
                    TopAppsList(apps: apps).padding(.top, 6)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .accessibilityElement(children: .combine)
    }

    private var action: MachineFixID? { check.needsAttention ? check.fix?.id : nil }

    private var resultText: String {
        switch check.state {
        case .waiting: ""
        case .running: "checking…"
        default: check.result ?? ""
        }
    }

    @ViewBuilder
    private var icon: some View {
        switch check.state {
        case .ok:
            Image(systemName: "checkmark")
                .font(.system(size: 9, weight: .heavy))
                .foregroundStyle(Tokens.done)
                .frame(width: 18, height: 18)
                .background(Tokens.doneBackground, in: Circle())
                .accessibilityLabel("Passed")
        case .warn:
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Tokens.caution)
                .accessibilityLabel("Warning")
        case .fail:
            Image(systemName: "xmark.octagon")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Tokens.stuck)
                .accessibilityLabel("Failed")
        case .running:
            ProgressView().controlSize(.mini).accessibilityLabel("Running")
        case .waiting:
            Circle()
                .strokeBorder(Tokens.text3, style: StrokeStyle(lineWidth: 1.5, dash: [2.5, 2]))
                .frame(width: 12, height: 12)
                .accessibilityLabel("Waiting")
        }
    }
}

private struct TopAppsList: View {
    let apps: [MachineApp]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(apps, id: \.name) { app in
                HStack {
                    Text(app.name).foregroundStyle(Tokens.text)
                    Spacer()
                    Text(MachineFormat.bytes(app.bytes)).font(Tokens.mono(11.5)).foregroundStyle(Tokens.text2)
                }
            }
        }
        .font(.system(size: 12))
        .padding(10)
        .background(Tokens.fill, in: .rect(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Top memory users")
    }
}

private struct InstalledToolsList: View {
    let tools: [MachineTool]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: "Installed tools", count: nil) { EmptyView() }
            VStack(spacing: 0) {
                ForEach(tools, id: \.name) { tool in
                    HStack(spacing: 10) {
                        Circle().fill(tool.state == .ok ? Tokens.done : Tokens.caution).frame(width: 7, height: 7)
                        Text(tool.name).font(.system(size: 13)).foregroundStyle(Tokens.text)
                        Spacer()
                        Text(tool.displayVersion).font(Tokens.mono(12)).foregroundStyle(tool.state == .ok ? Tokens.text2 : Tokens.caution)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 34)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.vertical, 4)
            .background(Tokens.raised, in: .rect(cornerRadius: 14, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Tokens.hair) }
        }
    }
}

private extension DiagnosticsReport {
    func with(state: State) -> DiagnosticsReport {
        var report = self
        report.state = state
        return report
    }
}

private extension DiagnosticCheck {
    func with(state: State) -> DiagnosticCheck {
        var check = self
        check.state = state
        return check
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
