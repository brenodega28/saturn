import SaturnCore
import SaturnUI
import SwiftUI

struct MachineHealthEntry: Identifiable, Hashable {
    let id: String
    let name: String
    let systemImage: String
    let health: HostHealth?

    var shortName: String {
        let host = name.split(separator: "@").last.map(String.init) ?? name
        return host.split(separator: ".").first.map(String.init) ?? host
    }

    var state: String {
        guard let health else { return "No health data" }
        if health.isOffline { return "Offline" }
        switch health.level {
        case .green: return "Healthy"
        case .amber: return "Under strain"
        case .red: return "Critical"
        }
    }

    var tooltip: String {
        let detail = health.map { $0.isOffline || $0.problems.isEmpty ? [] : $0.problems }
            ?? ["This daemon doesn’t report health yet. Update it to see CPU, memory and disk."]
        return (["\(name) · \(state)"] + detail).joined(separator: "\n")
    }
}

struct SidebarMachines: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { context in
            MachinesStrip(machines: model.orderedWorkspaces.map { Self.entry($0, now: context.date) })
        }
    }

    static func entry(_ workspace: DaemonWorkspace, now: Date) -> MachineHealthEntry {
        let connection = workspace.connection
        let hostName = connection.environment.hostName.replacing(/\.local$/, with: "")
        let name = workspace.isRemote || hostName.isEmpty ? workspace.displayName : hostName
        return MachineHealthEntry(id: workspace.id.uuidString, name: name, systemImage: workspace.systemImage, health: connection.hostHealth(now: now))
    }
}

struct MachinesStrip: View {
    let machines: [MachineHealthEntry]

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(machines) { MachineStripRow(machine: $0) }
        }
        .padding(EdgeInsets(top: 8, leading: 0, bottom: 2, trailing: 0))
        .overlay(alignment: .top) { Rectangle().fill(Tokens.hair).frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Machines")
    }
}

struct MachineStripRow: View {
    let machine: MachineHealthEntry
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(dotColor).frame(width: 7, height: 7)
            Image(systemName: machine.systemImage)
                .font(.system(size: 11))
                .foregroundStyle(Tokens.text3)
                .frame(width: 14)
            Text(machine.shortName)
                .font(.system(size: 12.5))
                .foregroundStyle(Tokens.text)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let health = machine.health, !health.isOffline {
                HStack(spacing: 3) {
                    MeterBar(percent: health.cpuPercent)
                    MeterBar(percent: health.memoryPercent)
                    MeterBar(percent: health.diskPercent)
                }
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(isHovered ? Tokens.hover : .clear, in: .rect(cornerRadius: 8, style: .continuous))
        .contentShape(.rect)
        .onHover { isHovered = $0 }
        .help(machine.tooltip)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(machine.name), \(machine.state)")
        .accessibilityValue(machine.health.map { $0.isOffline ? $0.hoverLines.joined(separator: ", ") : "\($0.summary). \($0.problems.joined(separator: ", "))" } ?? "")
    }

    private var dotColor: Color {
        switch machine.health?.level {
        case .green: Tokens.live
        case .amber: Tokens.caution
        case .red: Tokens.danger
        case nil: Tokens.text3
        }
    }
}

struct MeterBar: View {
    let percent: Double

    var body: some View {
        RoundedRectangle(cornerRadius: 2, style: .continuous)
            .fill(Tokens.fill)
            .frame(width: 4, height: 14)
            .overlay(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(color)
                    .frame(height: 14 * min(max(percent, 0), 100) / 100)
            }
            .clipShape(.rect(cornerRadius: 2, style: .continuous))
    }

    private var color: Color {
        percent >= 80 ? Tokens.stuck : percent >= 55 ? Tokens.need : Tokens.text3
    }
}
