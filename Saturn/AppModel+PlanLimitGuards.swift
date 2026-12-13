import SaturnCore
import SaturnUI
import Foundation

extension AppModel {
    var planLimitThreshold: Double {
        local.connection.live.environment.planLimitThreshold ?? PlanLimitGuard.defaultThreshold
    }

    func setPlanLimitThreshold(_ value: Double) async {
        let threshold = PlanLimitGuard.clampThreshold(value)
        await local.command("Couldn’t update the plan limit threshold", SettingsCommands.SetPlanLimitThreshold(threshold: threshold))
    }
}

extension Chat {
    var badgeProviders: [BadgeProvider] { BadgeProvider.ordered(names: providers, fallbackModels: []) }
}

extension DaemonWorkspace {
    func resumePlanLimitHold(_ run: Run, anyway: Bool) {
        guard let id = run.id else { return }
        let requestID = connection.hold(runID: id)?.requestId
        dispatch(
            anyway ? "Couldn’t resume the run" : "Couldn’t end the run",
            key: ActionKey.planLimit(run, resume: anyway),
            RunCommands.ResolveHold(runID: id, action: anyway ? .continue : .fail, requestID: requestID)
        )
    }
}
