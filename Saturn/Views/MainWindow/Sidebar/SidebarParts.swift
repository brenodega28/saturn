import SaturnCore
import SaturnUI
import SwiftUI

struct AddProjectButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu {
            Button("Open Folder…") { model.isOpenPanelPresented = true }
            Button("Open SSH Folder…") { model.isRemoteFolderPresented = true }
            Button("Clone Repository…") { model.isClonePresented = true }
            Divider()
            Button("New Project…") { model.newProject() }
        } label: {
            SidebarIconLabel(symbol: "folder.badge.plus")
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Add project")
        .accessibilityLabel("Add project")
    }
}

struct NewChatPicker: View {
    @Environment(AppModel.self) private var model
    @State private var filter = ""
    @State private var highlighted = 0
    @FocusState private var isFocused: Bool

    var body: some View {
        let matches = NewChatFilter.match(model.recentOpenProjects, name: \.project.name, filter: filter)
        VStack(alignment: .leading, spacing: 6) {
            Text("New chat in…").font(.system(size: 12, weight: .semibold)).foregroundStyle(Tokens.text2)
            TextField("Filter projects", text: $filter)
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(Tokens.fill, in: .rect(cornerRadius: 8, style: .continuous))
                .focused($isFocused)
                .onSubmit { pick(matches) }
                .onKeyPress(.downArrow) { highlighted = min(highlighted + 1, max(matches.count - 1, 0)); return .handled }
                .onKeyPress(.upArrow) { highlighted = max(highlighted - 1, 0); return .handled }
                .onChange(of: filter) { highlighted = 0 }
            if matches.isEmpty {
                Text("No project matches “\(filter)”. Check the spelling, or add it as a new project.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Tokens.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 6)
            }
            ForEach(Array(matches.enumerated()), id: \.offset) { index, match in
                Button { start(match) } label: {
                    HStack(spacing: 10) {
                        CommanderGlyph(badge: .none)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(match.project.name).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Tokens.text)
                            Text(match.project.isRemote ? match.project.location : (match.project.path as NSString).abbreviatingWithTildeInPath)
                                .font(.system(size: 11.5)).foregroundStyle(Tokens.text2).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        MachineLabel(workspace: match.workspace)
                        if index == highlighted { Text("⏎").font(.system(size: 11)).foregroundStyle(Tokens.text3) }
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 42)
                    .background(index == highlighted ? Tokens.selection : .clear, in: .rect(cornerRadius: 8, style: .continuous))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            Divider().overlay(Tokens.hair)
            Button("Add project…") {
                model.isNewChatPickerShown = false
                model.isOpenPanelPresented = true
            }
            .buttonStyle(.plain)
            .font(.system(size: 13))
            .foregroundStyle(Tokens.link)
        }
        .padding(12)
        .frame(width: 340)
        .onAppear { isFocused = true }
    }

    private func pick(_ matches: [(workspace: DaemonWorkspace, project: Project)]) {
        guard matches.indices.contains(highlighted) else { return }
        start(matches[highlighted])
    }

    private func start(_ match: (workspace: DaemonWorkspace, project: Project)) {
        model.isNewChatPickerShown = false
        match.workspace.startNewChat(in: match.project)
    }
}

enum NewChatFilter {
    static func match<Item>(_ items: [Item], name: (Item) -> String, filter: String) -> [Item] {
        let needle = filter.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return items }
        let prefix = items.filter { name($0).lowercased().hasPrefix(needle) }
        let other = items.filter { !name($0).lowercased().hasPrefix(needle) && name($0).lowercased().contains(needle) }
        return prefix + other
    }
}

struct MachineLabel: View {
    let workspace: DaemonWorkspace
    var size: CGFloat = 11
    var showsLocal = false

    var body: some View {
        if workspace.isRemote || showsLocal {
            HStack(spacing: 4) {
                Image(systemName: workspace.systemImage).font(.system(size: size - 1.5))
                Text(workspace.displayName).lineLimit(1).truncationMode(.tail)
            }
            .font(.system(size: size))
            .foregroundStyle(Tokens.text2)
            .help("On \(workspace.displayName)")
            .accessibilityElement(children: .combine)
            .accessibilityLabel("On \(workspace.displayName)")
        }
    }
}

struct SidebarFooter: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @State private var showsSpend = false

    var body: some View {
        footer
            .popover(isPresented: $showsSpend, arrowEdge: .top) { SpendPopover() }
    }

    @ViewBuilder
    private var footer: some View {
#if DEBUG
        SidebarFooterBar(weeklySpend: model.weeklySpend, usage: { model.open(.usage) }, settings: { openSettings() }, spend: { showsSpend.toggle() }, openEval: { model.open(.eval) })
#else
        SidebarFooterBar(weeklySpend: model.weeklySpend, usage: { model.open(.usage) }, settings: { openSettings() }) {
            showsSpend.toggle()
        }
#endif
    }
}

struct SidebarFooterBar: View {
    let weeklySpend: Double
    let usage: () -> Void
    let settings: () -> Void
    let spend: () -> Void
#if DEBUG
    var openEval: () -> Void = {}
#endif

    var body: some View {
        HStack(spacing: 2) {
            footerButton("Usage", symbol: "chart.bar", action: usage)
#if DEBUG
            footerButton("Eval", symbol: MainTool.eval.systemImage) { openEval() }
#endif
            footerButton("Settings (⌘,)", symbol: "gearshape", action: settings)
            Spacer()
            Button(action: spend) {
                HStack(spacing: 0) {
                    Text(String(format: "$%.0f", weeklySpend)).font(Tokens.mono(12)).foregroundStyle(Tokens.text)
                    Text(" · wk").font(.system(size: 12)).foregroundStyle(Tokens.text2)
                }
                .padding(.trailing, 6)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Spend this week")
        }
        .padding(EdgeInsets(top: 8, leading: 4, bottom: 2, trailing: 4))
        .overlay(alignment: .top) { Rectangle().fill(Tokens.hair).frame(height: 1) }
    }

    private func footerButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14))
                .foregroundStyle(Tokens.text2)
                .frame(width: 32, height: 32)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }
}

private struct SpendPopover: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        SpendLimitsCard(macs: model.macSpends, limits: model.planLimits) { model.open(.usage) }
            .task { await model.refreshPlanLimits() }
    }
}

struct SpendLimitsCard: View {
    let macs: [MacSpend]
    let limits: PlanLimits?
    var openUsage: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            spendSection
            Divider().overlay(Tokens.hair)
            claudeSection
            Divider().overlay(Tokens.hair)
            antigravitySection
            Button("Open Usage →", action: openUsage)
                .buttonStyle(.plain)
                .foregroundStyle(Tokens.link)
                .font(.system(size: 12.5))
        }
        .padding(14)
        .frame(width: 320)
    }

    private var spendSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                sectionTitle("Spend")
                Spacer()
                amountHeader("Week")
                amountHeader("Month")
            }
            ForEach(macs) { mac in
                spendRow(mac.name, spend: mac.spend, isOffline: mac.isOffline)
            }
            spendRow("Total", spend: MacSpend.total(macs), isTotal: true)
        }
    }

    private var claudeSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle("Claude")
            if let claude = limits?.claude {
                if claude.needsKeychainAccess {
                    note("Needs keychain access")
                } else if claude.needsSignIn {
                    note("Not signed in")
                } else if claude.session == nil && claude.week == nil {
                    note("No plan usage reported")
                } else {
                    if let session = claude.session {
                        limitRow("5-hour", PlanLimitsDisplay.used(session), PlanLimitsDisplay.resets(session.resetsAt, showsDay: false))
                    }
                    if let week = claude.week {
                        limitRow("Weekly", PlanLimitsDisplay.used(week), PlanLimitsDisplay.resets(week.resetsAt, showsDay: true))
                    }
                }
            } else {
                note("Checking…")
            }
        }
    }

    private var antigravitySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle("Antigravity")
            if let antigravity = limits?.antigravity {
                if antigravity.notInstalled {
                    note("Not installed")
                } else if antigravity.needsSignIn {
                    note("Not signed in")
                } else if antigravity.quotas.isEmpty {
                    note("No quotas reported")
                } else {
                    ForEach(PlanLimitsDisplay.groups(antigravity.quotas)) { group in
                        Text(group.name).font(.system(size: 12, weight: .medium)).foregroundStyle(Tokens.text)
                        if let quota = group.fiveHour {
                            limitRow("5-hour", PlanLimitsDisplay.left(quota), PlanLimitsDisplay.resets(quota.resetsAt, showsDay: false))
                        }
                        if let quota = group.weekly {
                            limitRow("Weekly", PlanLimitsDisplay.left(quota), PlanLimitsDisplay.resets(quota.resetsAt, showsDay: true))
                        }
                    }
                }
            } else {
                note("Checking…")
            }
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Tokens.text)
    }

    private func amountHeader(_ title: String) -> some View {
        Text(title).font(.system(size: 11)).foregroundStyle(Tokens.text3).frame(width: 56, alignment: .trailing)
    }

    private func spendRow(_ name: String, spend: SpendSummary, isOffline: Bool = false, isTotal: Bool = false) -> some View {
        HStack(spacing: 6) {
            Text(name).foregroundStyle(isTotal ? Tokens.text : Tokens.text2).lineLimit(1).truncationMode(.middle)
            if isOffline {
                Text("offline")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Tokens.text3)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Tokens.fill, in: .capsule)
            }
            Spacer()
            amount(spend.weekUSD)
            amount(spend.monthUSD)
        }
        .font(.system(size: 12, weight: isTotal ? .semibold : .regular))
        .opacity(isOffline ? 0.75 : 1)
    }

    private func amount(_ value: Double) -> some View {
        Text(PlanLimitsDisplay.dollars(value)).font(Tokens.mono(11.5)).frame(width: 56, alignment: .trailing)
    }

    private func limitRow(_ title: String, _ value: String, _ reset: String?) -> some View {
        HStack {
            Text(title).foregroundStyle(Tokens.text2)
            Spacer()
            Text(value).font(Tokens.mono(11.5))
            if let reset {
                Text(reset).foregroundStyle(Tokens.text3)
            }
        }
        .font(.system(size: 12))
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Tokens.text2)
    }
}
