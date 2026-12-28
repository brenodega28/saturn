import SaturnCore
import SaturnUI
import SwiftUI

extension EnvironmentReport {
    var resolvedAntigravityStatus: AntigravityStatus {
        if let agyStatus { return agyStatus }
        switch agy {
        case nil, .missing?:
            return .notInstalled
        case .broken(_, let message)?:
            return .broken(message: message)
        case .found?:
            if let problem = agyProblem {
                return .signedOut(problem: problem)
            }
            let count = agyModels?.count ?? 0
            return .signedIn(account: nil, authMethod: nil, verified: count > 0, modelCount: count, problem: nil)
        }
    }
}

struct AccountsSettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        SettingsPage("Accounts", subtitle: "Applies to every project. A change takes effect on each agent’s next turn.") {
            if let environment = model.environment {
                AccountsSettingsContent(
                    provider: environment.provider,
                    antigravityStatus: environment.resolvedAntigravityStatus,
                    agyCheck: environment.agy,
                    busyAction: model.antigravityAuthAction,
                    antigravityError: model.antigravityAuthError,
                    lastVerifiedAt: model.antigravityLastVerifiedAt,
                    onChooseProvider: { mode in Task { await model.chooseProvider(mode) } },
                    onSaveAPIKey: { key in Task { await model.saveAPIKey(key) } },
                    onRemoveAPIKey: { Task { await model.removeAPIKey() } },
                    onSignInAntigravity: { Task { await model.signInAntigravity() } },
                    onSignOutAntigravity: { Task { await model.signOutAntigravity() } },
                    onVerifyAntigravity: { Task { await model.verifyAntigravity() } }
                )
            }
        }
    }
}

struct AccountsSettingsContent: View {
    let provider: ProviderStatus
    let antigravityStatus: AntigravityStatus
    var agyCheck: ToolCheck?
    var busyAction: AntigravityAuthAction?
    var antigravityError: String?
    var lastVerifiedAt: Date?
    var onChooseProvider: (ProviderMode) -> Void = { _ in }
    var onSaveAPIKey: (String) -> Void = { _ in }
    var onRemoveAPIKey: () -> Void = {}
    var onSignInAntigravity: () -> Void = {}
    var onSignOutAntigravity: () -> Void = {}
    var onVerifyAntigravity: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    ProviderIcon(providerID: ModelCatalog.claudeProviderID, size: 18)
                    Text("Claude")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Tokens.text)
                    Spacer()
                    Text(provider.summary)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(provider.isOK ? Theme.successText : Tokens.text2)
                }
                ProviderChoiceContent(
                    status: provider,
                    onChoose: onChooseProvider,
                    onSaveKey: onSaveAPIKey,
                    onRemoveKey: onRemoveAPIKey
                )
            }
            .padding(16)
            .sectionCard()

            AntigravityAccountContent(
                status: antigravityStatus,
                agyCheck: agyCheck,
                busyAction: busyAction,
                error: antigravityError,
                lastVerifiedAt: lastVerifiedAt,
                onSignIn: onSignInAntigravity,
                onSignOut: onSignOutAntigravity,
                onVerify: onVerifyAntigravity
            )
            .padding(16)
            .sectionCard()
        }
    }
}

struct AntigravityAccountContent: View {
    let status: AntigravityStatus
    var agyCheck: ToolCheck?
    var busyAction: AntigravityAuthAction?
    var error: String?
    var lastVerifiedAt: Date?
    var showsHeader = true
    var onSignIn: () -> Void = {}
    var onSignOut: () -> Void = {}
    var onVerify: () -> Void = {}

    private var isBusy: Bool { busyAction != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsHeader {
                HStack(spacing: 8) {
                    ProviderIcon(providerID: ModelCatalog.antigravityProviderID, size: 18)
                    Text("Antigravity")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Tokens.text)
                    Spacer()
                    Text(statusSummary)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(statusColor)
                }
            }

            statusDetail

            if busyAction == .signingIn {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Waiting for Google sign-in in your browser…")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryText)
                }
            } else if busyAction == .signingOut {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Signing out of Antigravity…")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryText)
                }
            } else if busyAction == .verifying {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Verifying Antigravity account and models…")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryText)
                }
            }

            if let error, !error.isEmpty {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Tokens.caution)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }

            actionButtons
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var statusDetail: some View {
        switch status {
        case .notInstalled:
            Text("Install the \(Text("agy").font(Theme.monospaced)) CLI, then verify or sign in with Google.")
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

        case .broken(let message):
            VStack(alignment: .leading, spacing: 4) {
                if let path = agyCheck?.path {
                    Text(path.path.abbreviatingHome)
                        .font(Theme.monospaced)
                        .foregroundStyle(Theme.tertiaryText)
                }
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Tokens.caution)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }

        case .signedOut(let problem):
            VStack(alignment: .leading, spacing: 4) {
                Text("Sign in with Google to use Antigravity models across your projects.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if let problem, !problem.isEmpty {
                    Text(problem)
                        .font(.system(size: 12))
                        .foregroundStyle(Tokens.caution)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

        case .signedIn(let account, let authMethod, let verified, let modelCount, let problem):
            VStack(alignment: .leading, spacing: 6) {
                if verified && modelCount > 0 && problem == nil {
                    Label(
                        account.map { "Signed in as \($0)" } ?? "Signed in",
                        systemImage: "person.crop.circle.badge.checkmark"
                    )
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.successText)

                    Text(verifiedDetail(authMethod: authMethod, modelCount: modelCount))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    if let account {
                        let suffix = authMethod.map { " (\($0))" } ?? ""
                        Text("Signed in as \(account)\(suffix)")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Tokens.text)
                    }
                    Label(
                        problem ?? "Couldn’t verify Antigravity credentials.",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.system(size: 12))
                    .foregroundStyle(Tokens.caution)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                }
            }
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        HStack(spacing: 8) {
            switch status {
            case .notInstalled, .broken:
                Button("Verify", action: onVerify)
                    .buttonStyle(.pill)
                    .disabled(isBusy)

            case .signedOut:
                Button("Sign In with Google", action: onSignIn)
                    .buttonStyle(.primaryPill)
                    .disabled(isBusy)
                Button("Verify", action: onVerify)
                    .buttonStyle(.pill)
                    .disabled(isBusy)

            case .signedIn(_, _, let verified, let modelCount, let problem):
                let isVerified = verified && modelCount > 0 && problem == nil
                if !isVerified {
                    Button("Sign In Again", action: onSignIn)
                        .buttonStyle(.primaryPill)
                        .disabled(isBusy)
                }
                Button("Verify", action: onVerify)
                    .buttonStyle(.pill)
                    .disabled(isBusy)
                Button("Sign Out", role: .destructive, action: onSignOut)
                    .buttonStyle(.pill)
                    .disabled(isBusy)
            }
        }
    }

    private func verifiedDetail(authMethod: String?, modelCount: Int) -> String {
        var parts: [String] = []
        if let authMethod, !authMethod.isEmpty {
            parts.append(authMethod)
        }
        parts.append("\(modelCount) \(modelCount == 1 ? "model" : "models") verified")
        if let lastVerifiedAt {
            parts.append("Checked \(lastVerifiedAt.formatted(date: .omitted, time: .shortened))")
        }
        return parts.joined(separator: " · ")
    }

    var statusSummary: String {
        switch status {
        case .notInstalled: "Not installed"
        case .broken: "Fails to run"
        case .signedOut: "Not signed in"
        case .signedIn(_, _, let verified, let modelCount, let problem):
            (verified && modelCount > 0 && problem == nil) ? "Verified" : "Needs attention"
        }
    }

    private var statusColor: Color {
        switch status {
        case .notInstalled: Tokens.text3
        case .broken, .signedOut: Tokens.caution
        case .signedIn(_, _, let verified, let modelCount, let problem):
            (verified && modelCount > 0 && problem == nil) ? Theme.successText : Tokens.caution
        }
    }
}
