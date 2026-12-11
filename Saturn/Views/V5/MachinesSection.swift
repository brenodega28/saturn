import SaturnCore
import SaturnUI
import SwiftUI

struct MachineHealthEntry: Identifiable, Hashable {
    let id: String
    let name: String
    let systemImage: String
    let health: HostHealth?
}

struct SidebarMachines: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { context in
            MachinesSection(machines: model.orderedWorkspaces.map { Self.entry($0, now: context.date) })
        }
    }

    static func entry(_ workspace: DaemonWorkspace, now: Date) -> MachineHealthEntry {
        let connection = workspace.connection
        let hostName = connection.environment.hostName.replacing(/\.local$/, with: "")
        let name = workspace.isRemote || hostName.isEmpty ? workspace.displayName : hostName
        return MachineHealthEntry(id: workspace.id.uuidString, name: name, systemImage: workspace.systemImage, health: connection.hostHealth(now: now))
    }
}

struct MachinesSection: View {
    let machines: [MachineHealthEntry]
    var expandedIDs: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Machines")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Tokens.text2)
                .padding(.horizontal, 8)
                .frame(height: 24)
                .accessibilityAddTraits(.isHeader)
            ForEach(machines) { machine in
                MachineHealthRow(machine: machine, showsProblems: expandedIDs.contains(machine.id))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Machines")
    }
}

struct MachineHealthRow: View {
    let machine: MachineHealthEntry
    var showsProblems = false
    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            StatusDot(lightColor, size: 8).padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(machine.name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Tokens.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    Image(systemName: machine.systemImage)
                        .font(.system(size: 11))
                        .foregroundStyle(Tokens.text3)
                }
                Text(machine.health?.summary ?? "No health data")
                    .font(Tokens.mono(11.5))
                    .foregroundStyle(machine.health?.isOffline == true ? Tokens.danger : Tokens.text2)
                    .lineLimit(1)
                if isHovered || showsProblems {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(hoverLines, id: \.self) { line in
                            Text(line).font(.system(size: 12)).foregroundStyle(Tokens.text2)
                        }
                    }
                    .padding(.top, 3)
                }
            }
        }
        .padding(EdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 8))
        .background(isHovered ? Tokens.hover : .clear, in: .rect(cornerRadius: 9, style: .continuous))
        .contentShape(.rect)
        .onHover { isHovered = $0 }
        .help(hoverLines.joined(separator: "\n"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(machine.name), \(machine.health?.summary ?? "no health data")")
        .accessibilityValue(hoverLines.joined(separator: ", "))
    }

    private var hoverLines: [String] {
        machine.health?.hoverLines ?? ["This daemon doesn’t report health yet. Update it to see CPU, memory and disk."]
    }

    private var lightColor: Color {
        switch machine.health?.level {
        case .green: Tokens.live
        case .amber: Tokens.caution
        case .red: Tokens.danger
        case nil: Tokens.text3
        }
    }
}
