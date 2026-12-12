import SaturnCore
import SaturnUI
import SwiftUI

struct HostCapabilitiesSection: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let project: Project
    @State private var isChecking = false

    var body: some View {
        HostCapabilitiesCard(
            capabilities: workspace.hostCapabilities(for: project), hostName: workspace.hostName(for: project), isChecking: isChecking
        ) {
            isChecking = true
            Task {
                await workspace.recheckHostCapabilities(for: project)
                isChecking = false
            }
        }
    }
}

struct HostCapabilitiesCard: View {
    let capabilities: HostCapabilities?
    let hostName: String
    let isChecking: Bool
    let recheck: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ProjectSectionHeading(title: "Host capabilities", detail: hostName) {
                if isChecking {
                    ProgressView().controlSize(.small)
                } else {
                    ProjectLinkButton(title: "Re-check", action: recheck)
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                if let capabilities {
                    ForEach(Array(HostCapability.allCases.enumerated()), id: \.element) { index, capability in
                        if index > 0 { Divider().overlay(Tokens.hair) }
                        CapabilityRow(capability: capability, isFound: capabilities.has(capability), detail: capabilities.detail(capability))
                    }
                    Divider().overlay(Tokens.hair)
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        Text("Checked \(Self.age(of: capabilities.checkedAt, at: context.date))")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Tokens.text3)
                            .padding(.vertical, 9)
                    }
                } else {
                    Text(isChecking ? "Checking what this machine can run…" : "Not checked yet.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Tokens.text2)
                        .padding(.vertical, 11)
                }
            }
            .padding(.horizontal, 14)
            .projectCard(radius: 12)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Host capabilities")
    }

    static func age(of date: Date, at now: Date) -> String {
        guard now.timeIntervalSince(date) >= 60 else { return "just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: now)
    }
}

private struct CapabilityRow: View {
    let capability: HostCapability
    let isFound: Bool
    let detail: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: isFound ? "checkmark.circle.fill" : "xmark.circle")
                .font(.system(size: 12))
                .foregroundStyle(isFound ? Tokens.done : Tokens.caution)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(capability.title).foregroundStyle(Tokens.text)
                    Text(isFound ? "Found" : "Missing").foregroundStyle(isFound ? Tokens.done : Tokens.caution)
                }
                .font(.system(size: 12.5, weight: .medium))
                if let detail {
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Tokens.text2)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }
}

struct ExpectationDowngradeNotice: View {
    let expectations: EffectiveExpectations

    var body: some View {
        if expectations.isDowngraded {
            VStack(alignment: .leading, spacing: 6) {
                Label("Testing adapted to this host", systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Tokens.caution)
                ForEach(expectations.downgrades, id: \.expectation) { entry in
                    Text(entry.summary)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Tokens.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let note = expectations.note {
                    Text(note)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Tokens.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .textSelection(.enabled)
            .padding(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Tokens.cautionBackground, in: .rect(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Tokens.cautionLine))
            .accessibilityElement(children: .combine)
        }
    }
}
