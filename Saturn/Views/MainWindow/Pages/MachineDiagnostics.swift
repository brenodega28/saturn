import SaturnCore
import SaturnUI
import SwiftUI

struct DiagnosticsCard: View {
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

struct DiagnosticRow: View {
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

struct TopAppsList: View {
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

struct InstalledToolsList: View {
    let tools: [MachineTool]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            MachineSectionTitle(title: "Installed tools", count: nil) { EmptyView() }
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

extension DiagnosticsReport {
    func with(state: State) -> DiagnosticsReport {
        var report = self
        report.state = state
        return report
    }
}

extension DiagnosticCheck {
    func with(state: State) -> DiagnosticCheck {
        var check = self
        check.state = state
        return check
    }
}
