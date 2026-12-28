import SaturnUI
import SwiftUI

struct TaskMachineLabel: View {
    let name: String
    var size: CGFloat = 11

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "desktopcomputer").font(.system(size: size - 1, weight: .medium))
            Text(name).lineLimit(1)
        }
        .font(.system(size: size))
        .foregroundStyle(Tokens.text2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Runs on \(name)")
    }
}

struct CommanderMachineCaption: View {
    let machineName: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.triangle.branch").font(.system(size: 11, weight: .semibold))
            Text("Commander on \(machineName)").font(.system(size: 12, weight: .medium))
        }
        .foregroundStyle(Tokens.link)
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(Tokens.fill, in: Capsule())
        .accessibilityElement(children: .combine)
    }
}
