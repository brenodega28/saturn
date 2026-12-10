import SaturnCore
import Foundation
import Observation

extension AppModel {
    static let usageResetPointKey = "usage.resetPoint"

    var usageResetPoint: Date? {
        let interval = AppDefaults.store.double(forKey: Self.usageResetPointKey)
        return interval > 0 ? Date(timeIntervalSince1970: interval) : nil
    }

    func resetUsage(at date: Date = .now) {
        AppDefaults.store.set(date.timeIntervalSince1970, forKey: Self.usageResetPointKey)
    }

    func clearUsageReset() {
        AppDefaults.store.removeObject(forKey: Self.usageResetPointKey)
    }

    func usageReport(period: UsagePeriod) -> UsageReport? {
        local.usageReport(period: period)
    }

    var displayedUsageTotals: UsageTotals { local.displayedUsageTotals }

    var macSpends: [MacSpend] { orderedWorkspaces.map(\.macSpend) }

    var spendTotals: SpendSummary { MacSpend.total(macSpends) }

    var monthlySpend: Double { spendTotals.monthUSD }

    var weeklySpend: Double { spendTotals.weekUSD }

    var planLimits: PlanLimits? { local.live.planLimits }

    func refreshPlanLimits() async {
        _ = try? await local.send(UsageCommands.RefreshLimits())
    }
}

extension DaemonWorkspace {
    func usageReport(period: UsagePeriod) -> UsageReport? {
        _ = connection.usageRevision
        return try? database.usageReport(period: period, totalsCountingSince: app.usageResetPoint)
    }

    var displayedUsageTotals: UsageTotals {
        _ = connection.usageRevision
        return (try? database.usageTotals(countingSince: app.usageResetPoint)) ?? UsageTotals()
    }

    var macSpend: MacSpend {
        let resolved = MacSpend.resolve(live: daemonSpend, lastKnown: lastKnownSpend, isConnected: isConnected) { replicaSpend }
        return MacSpend(id: id.uuidString, name: displayName, spend: resolved.spend, isOffline: resolved.isOffline)
    }

    private var daemonSpend: SpendSummary? {
        guard let reset = app.usageResetPoint, reset > (UsagePeriod.month.start(at: .now) ?? .distantPast) else { return live.spend }
        return nil
    }

    var replicaSpend: SpendSummary {
        _ = connection.usageRevision
        return (try? database.spendSummary(countingSince: app.usageResetPoint)) ?? SpendSummary()
    }

    func migrateSettingsToDaemon() async {
        let migratedKey = "daemon.settingsMigrated.\(id.uuidString.lowercased())"
        guard !AppDefaults.store.bool(forKey: migratedKey),
              let settings = try? await send(SettingsCommands.Get()) else { return }
        if settings.providerMode == nil, let mode = app.providerMode {
            _ = try? await send(SettingsCommands.SetProviderMode(mode: mode))
        }
        AppDefaults.store.set(true, forKey: migratedKey)
    }
}
