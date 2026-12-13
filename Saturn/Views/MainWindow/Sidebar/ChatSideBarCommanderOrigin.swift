import SaturnCore
import SaturnUI
import SwiftUI

struct OriginCommit: Codable, Sendable, Hashable, Identifiable {
    var sha: String
    var subject: String
    var date: Date

    var id: String { sha }
}

struct OriginStatus: Codable, Sendable, Hashable {
    var branch: String
    var upstream: String?
    var ahead: Int
    var behind: Int
    var recent: [OriginCommit]
    var checkedAt: Date
    var error: String?
}

struct OriginPushResult: Codable, Sendable, Hashable {
    var ok: Bool
    var output: String
}

enum OriginCommands {
    struct Status: DaemonCommand {
        static let name = "project.originStatus"
        typealias Response = OriginStatus
        var projectId: Int64
    }

    struct Push: DaemonCommand {
        static let name = "project.push"
        typealias Response = OriginPushResult
        var projectId: Int64
    }
}

struct CommanderOriginState: Equatable {
    var status: OriginStatus?
    var error: String?
    var pushError: String?
    var isPushing = false

    var message: String? { pushError ?? error ?? status?.error }
}

enum OriginSummary {
    static func counts(_ status: OriginStatus) -> String {
        let pushed = status.ahead == 1 ? "1 commit not pushed" : "\(status.ahead) commits not pushed"
        return "\(pushed) / \(status.behind) behind"
    }
}

struct OriginSection: View {
    let state: CommanderOriginState
    let push: () -> Void
    @State private var isConfirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "Main vs origin")
            VStack(alignment: .leading, spacing: 8) {
                if let status = state.status {
                    header(status)
                    ForEach(status.recent.prefix(5)) { commit in
                        HStack(spacing: 8) {
                            Text(commit.sha.prefix(7)).font(Tokens.mono(11)).foregroundStyle(Tokens.text3)
                            Text(commit.subject).font(.system(size: 12)).foregroundStyle(Tokens.text).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                    }
                } else if state.message == nil {
                    Text("Checking origin…").font(.system(size: 12)).foregroundStyle(Tokens.text3)
                }
                if let message = state.message {
                    Text(message).font(.system(size: 11.5)).foregroundStyle(Tokens.stuck).lineLimit(3).textSelection(.enabled)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .sideCard()
        }
    }

    private func header(_ status: OriginStatus) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(OriginSummary.counts(status)).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Tokens.text)
                Text(status.upstream ?? "No upstream for \(status.branch)").font(Tokens.mono(11)).foregroundStyle(Tokens.text3).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button(state.isPushing ? "Pushing…" : "Push") { isConfirming = true }
                .buttonStyle(SmallPillStyle(isPrimary: true))
                .disabled(state.isPushing || status.ahead == 0 || status.upstream == nil)
                .confirmationDialog("Push \(status.branch) to \(status.upstream ?? "origin")?", isPresented: $isConfirming, titleVisibility: .visible) {
                    Button("Push", action: push)
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("\(status.ahead) \(status.ahead == 1 ? "commit goes" : "commits go") to the remote.")
                }
        }
    }
}
