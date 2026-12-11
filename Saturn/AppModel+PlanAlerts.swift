import Foundation
import Observation
import SaturnCore
import UserNotifications

extension AppModel {
    static func seenPlanAlertsKey(_ daemon: DaemonID) -> String {
        "planAlerts.seen.\(daemon.uuidString)"
    }

    func observePlanAlerts() {
        withObservationTracking {
            for workspace in orderedWorkspaces {
                _ = workspace.isConnected
                _ = workspace.live.planAlerts
            }
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.postPlanAlerts()
                self.observePlanAlerts()
            }
        }
        postPlanAlerts()
    }

    func postPlanAlerts() {
        for workspace in orderedWorkspaces where workspace.isConnected && !workspace.live.planAlerts.isEmpty {
            let unseen = takeUnseenPlanAlerts(workspace.live.planAlerts, daemon: workspace.id)
            guard NotificationPreferences.isPlanLimitsEnabled else { continue }
            for alert in unseen {
                post(alert, daemon: workspace.id, machine: workspace.displayName)
            }
        }
    }

    private func takeUnseenPlanAlerts(_ alerts: [PlanLimitAlert], daemon: DaemonID) -> [PlanLimitAlert] {
        let key = Self.seenPlanAlertsKey(daemon)
        var seen = AppDefaults.store.data(forKey: key).flatMap { try? JSONDecoder().decode(SeenPlanAlerts.self, from: $0) } ?? SeenPlanAlerts()
        let unseen = seen.take(alerts)
        if let data = try? JSONEncoder().encode(seen) { AppDefaults.store.set(data, forKey: key) }
        return unseen
    }

    private func post(_ alert: PlanLimitAlert, daemon: DaemonID, machine: String) {
        let content = UNMutableNotificationContent()
        content.title = PlanLimitAlertNotice.title(alert)
        content.subtitle = machine
        content.body = PlanLimitAlertNotice.body(alert)
        content.sound = .default
        content.threadIdentifier = "plan-limits"
        let request = UNNotificationRequest(identifier: "plan-\(daemon.uuidString)-\(alert.id)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
