import AppKit
import SaturnCore
import SaturnUI
import SwiftUI

enum NotificationPreferences {
    static func key(_ kind: ChatRequestKind) -> String {
        "notify.\(kind.rawValue)"
    }

    static func isEnabled(_ kind: ChatRequestKind) -> Bool {
        AppDefaults.store.object(forKey: key(kind)) as? Bool ?? true
    }

    static func key(_ event: ChatNotificationEvent) -> String {
        "notify.chat.\(event.rawValue)"
    }

    static func isEnabled(_ event: ChatNotificationEvent) -> Bool {
        AppDefaults.store.object(forKey: key(event)) as? Bool ?? (event != .chatReply)
    }

    static let planLimitsKey = "notify.planLimits"

    static var isPlanLimitsEnabled: Bool {
        AppDefaults.store.object(forKey: planLimitsKey) as? Bool ?? true
    }
}

struct AppSettingsView: View {
    static let tabKey = "settings.tab"
    let updater: Updater
    @AppStorage(AppSettingsView.tabKey, store: AppDefaults.store) private var tab = "general"
    @Environment(AppModel.self) private var model

    var body: some View {
        TabView(selection: $tab) {
            Tab("General", systemImage: "gearshape", value: "general") { AppGeneralSettings(clearAllData: { try await model.clearAllData() }) }
            Tab("Accounts", systemImage: "person.crop.circle", value: "accounts") { AccountsSettings() }
            Tab("Engines", systemImage: "terminal", value: "engines") { EnginesSettings() }
            Tab("Servers", systemImage: "server.rack", value: "servers") { ServersSettings() }
            Tab("Remote Access", systemImage: "iphone.radiowaves.left.and.right", value: "remote") { SettingsPane { RemoteAccessSettingsView() } }
            Tab("Key Bindings", systemImage: "keyboard", value: "keys") {
                KeyBindingsEditor().padding(20)
            }
            Tab("Notifications", systemImage: "bell", value: "notifications") { NotificationSettings() }
            Tab("Locations", systemImage: "folder", value: "locations") { LocationSettings() }
            Tab("Updates", systemImage: "arrow.clockwise", value: "updates") { UpdateSettings(updater: updater) }
            Tab("Editor Font", systemImage: "textformat", value: "font") { EditorFontSettings() }
        }
        .frame(width: 720, height: 560)
    }
}

struct SettingsPane<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                content
                Text("These settings apply to every project. Project settings (skills, checks, docs) live in each project’s Settings tab.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.secondaryText)
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct AppGeneralSettings: View {
    let clearAllData: @MainActor () async throws -> Void
    @AppStorage(Appearance.storageKey, store: AppDefaults.store) private var appearance = Appearance.fallback
    @State private var isConfirmingClear = false
    @State private var isClearing = false
    @State private var clearError: String?

    var body: some View {
        SettingsPane {
            VStack(alignment: .leading, spacing: 8) {
                Text("Appearance").font(.system(size: 13, weight: .semibold))
                Picker("Appearance", selection: $appearance) {
                    ForEach(Appearance.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Text("System follows macOS and switches with it.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.secondaryText)
            }
            ClearAllDataRow(isClearing: isClearing, error: clearError) { isConfirmingClear = true }
        }
        .alert(ClearAllDataCopy.title, isPresented: $isConfirmingClear) {
            Button(ClearAllDataCopy.confirmButton, role: .destructive) { startClearing() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(ClearAllDataCopy.message)
        }
    }

    private func startClearing() {
        isClearing = true
        clearError = nil
        Task {
            do {
                try await clearAllData()
            } catch {
                clearError = error.localizedDescription
                isClearing = false
            }
        }
    }
}

struct ClearAllDataRow: View {
    let isClearing: Bool
    let error: String?
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Text("Reset").font(.system(size: 13, weight: .semibold))
            HStack(spacing: 8) {
                Button("Clear All Data…", role: .destructive, action: action)
                    .disabled(isClearing)
                if isClearing { ProgressView().controlSize(.small) }
            }
            Text("Deletes Saturn’s projects list, chats, tasks, runs, settings and saved API key, then restarts Saturn. Your repos stay untouched.")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.secondaryText)
            if let error {
                Text(error).font(.system(size: 11.5)).foregroundStyle(Theme.danger)
            }
        }
    }
}

struct ClearAllDataConfirmCard: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 34)).foregroundStyle(Theme.warning)
            Text(ClearAllDataCopy.title).font(.system(size: 13, weight: .bold))
            Text(ClearAllDataCopy.message)
                .font(.system(size: 11.5))
                .multilineTextAlignment(.center)
            VStack(spacing: 6) {
                Text(ClearAllDataCopy.confirmButton).foregroundStyle(Theme.danger).frame(maxWidth: .infinity).padding(.vertical, 5)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                Text("Cancel").frame(maxWidth: .infinity).padding(.vertical, 5)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(20)
        .frame(width: 280)
        .background(Tokens.side, in: RoundedRectangle(cornerRadius: 14))
        .padding(20)
    }
}

private struct AccountsSettings: View {
    var body: some View {
        SettingsPane {
            ClaudeAccessSettings()
        }
    }
}

private struct EnginesSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        SettingsPane {
            ToolsSettings()
            HStack {
                Button("Check Again") { Task { await model.checkEnvironment() } }
                    .disabled(model.isCheckingEnvironment)
                if model.isCheckingEnvironment { ProgressView().controlSize(.small) }
            }
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Switch subscriptions automatically when one reaches its limit", isOn: Binding(
                    get: { model.autoFailover },
                    set: { enabled in Task { await model.setAutoFailover(enabled) } }
                ))
                Text("When Claude Code or Antigravity hits a rate or plan limit, Saturn automatically moves turns to the other available subscription.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.secondaryText)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .sectionCard()
            PlanLimitThresholdRow()
            Text("Claude Code and Antigravity are supported. Pick a model from either engine in any chat, agent or role.")
                .font(.system(size: 11.5)).foregroundStyle(Theme.secondaryText)
        }
    }
}

private struct PlanLimitThresholdRow: View {
    @Environment(AppModel.self) private var model
    @State private var value = PlanLimitGuard.defaultThreshold

    var body: some View {
        PlanLimitThresholdControl(value: $value)
            .onAppear { value = model.planLimitThreshold }
            .onChange(of: value) { _, new in Task { await model.setPlanLimitThreshold(new) } }
    }
}

struct PlanLimitThresholdControl: View {
    @Binding var value: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Pause tasks at")
                Spacer()
                Text("\(Int((value * 100).rounded()))%").monospacedDigit().foregroundStyle(Theme.secondaryText)
            }
            Slider(value: $value, in: PlanLimitGuard.thresholdRange, step: 0.01)
                .accessibilityLabel("Plan limit threshold")
            Text("When a subscription window reaches this share of its limit, running tasks finish their current turn and pause until it resets. Chats keep working.")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.secondaryText)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .sectionCard()
    }
}

struct NotificationSettings: View {
    @State private var revision = 0

    var body: some View {
        SettingsPane {
            Text("Notify me about").font(.system(size: 13, weight: .semibold))
            VStack(alignment: .leading, spacing: 6) {
                ForEach(ChatRequestKind.allCases, id: \.self) { kind in
                    Toggle(RequestNotifier.kindTitle(kind), isOn: Binding(
                        get: { _ = revision; return NotificationPreferences.isEnabled(kind) },
                        set: {
                            AppDefaults.store.set($0, forKey: NotificationPreferences.key(kind))
                            revision += 1
                        }
                    ))
                }
            }
            Text("Commander chat").font(.system(size: 13, weight: .semibold))
            VStack(alignment: .leading, spacing: 6) {
                ForEach(ChatNotificationEvent.allCases, id: \.self) { event in
                    Toggle(RequestNotifier.eventTitle(event), isOn: Binding(
                        get: { _ = revision; return NotificationPreferences.isEnabled(event) },
                        set: {
                            AppDefaults.store.set($0, forKey: NotificationPreferences.key(event))
                            revision += 1
                        }
                    ))
                }
            }
            Text("Usage").font(.system(size: 13, weight: .semibold))
            VStack(alignment: .leading, spacing: 2) {
                Toggle("Plan limits", isOn: Binding(
                    get: { _ = revision; return NotificationPreferences.isPlanLimitsEnabled },
                    set: {
                        AppDefaults.store.set($0, forKey: NotificationPreferences.planLimitsKey)
                        revision += 1
                    }
                ))
                Text("When a Claude or Antigravity session or weekly limit reaches 25%, 50% or 75% on any machine")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.secondaryText)
            }
            Button("Open System Notification Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") { NSWorkspace.shared.open(url) }
            }
        }
    }
}

private struct LocationSettings: View {
    var body: some View {
        SettingsPane {
            location("Saturn data", detail: "Database, transcripts, attachments and run evidence", url: AppPaths.standard.root)
            location("Debug logs", detail: "Traces of runs and chats, kept for a week", url: AppPaths.standard.debugLogsDirectory)
            VStack(alignment: .leading, spacing: 2) {
                Text("Worktrees").font(.system(size: 12.5, weight: .semibold))
                Text("Each project keeps agent worktrees in .crew/ next to its code. Change the setup script and ports in a project’s Settings › Workspaces.")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.secondaryText)
            }
        }
    }

    private func location(_ title: String, detail: String, url: URL) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12.5, weight: .semibold))
                Text(detail).font(.system(size: 11.5)).foregroundStyle(Theme.secondaryText)
                Text(url.path.abbreviatingHome).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled)
            }
            Spacer()
            Button("Show in Finder") {
                try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        }
    }
}

private struct UpdateSettings: View {
    let updater: Updater
    @State private var automatic = false

    var body: some View {
        SettingsPane {
            if updater.isConfigured {
                Toggle("Check for updates automatically", isOn: Binding(get: { automatic }, set: {
                    automatic = $0
                    updater.automaticallyChecks = $0
                }))
                Text(updater.lastChecked.map { "Last checked \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Not checked yet")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.secondaryText)
                Button("Check Now") { updater.checkForUpdates() }
            } else {
                Text("Updates aren’t configured in this build.").foregroundStyle(Theme.secondaryText)
            }
            Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")")
                .font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Theme.secondaryText)
        }
        .onAppear { automatic = updater.isConfigured && updater.automaticallyChecks }
    }
}

private struct EditorFontSettings: View {
    @AppStorage(CodeStyle.fontSizeKey, store: AppDefaults.store) private var size = CodeStyle.defaultFontSize

    var body: some View {
        SettingsPane {
            HStack {
                Text("Code size")
                Slider(value: $size, in: 10...18, step: 0.5).frame(width: 220)
                Text("\(size.formatted(.number.precision(.fractionLength(1)))) pt").font(.system(size: 12, design: .monospaced))
                Button("Default") { size = CodeStyle.defaultFontSize }.disabled(size == CodeStyle.defaultFontSize)
            }
            Text("def create_refund(order, amount):\n    return gateway.refund(order.payment_id, amount)")
                .font(.system(size: size, design: .monospaced))
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(CodeStyle.background, in: .rect(cornerRadius: 10))
            Text("Used by the source editor, file tabs and code blocks in transcripts.")
                .font(.system(size: 11.5)).foregroundStyle(Theme.secondaryText)
        }
    }
}
