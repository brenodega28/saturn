import SaturnCore
import SaturnUI
import SwiftUI

struct WaitingBadge: View {
    let waitingOn: [String]

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "hourglass")
            Text("Waiting on \(waitingOn.first ?? "")").lineLimit(1).truncationMode(.tail)
            if waitingOn.count > 1 { Text("+\(waitingOn.count - 1)").fixedSize() }
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(Tokens.text2)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(Tokens.fill, in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ChatStage.waitingDetail(waitingOn) ?? "")
    }
}

struct WaitingBanner: View {
    let waitingOn: [String]

    var body: some View {
        if let detail = ChatStage.waitingDetail(waitingOn) {
            HStack(spacing: 10) {
                Image(systemName: "hourglass").foregroundStyle(Tokens.text2).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(detail).font(.system(size: 13, weight: .semibold)).foregroundStyle(Tokens.text)
                    Text("This task starts on its own, from the updated base branch, once everything it waits on has merged.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Tokens.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(Tokens.fill, in: .rect(cornerRadius: 12, style: .continuous))
            .accessibilityElement(children: .combine)
        }
    }
}

struct RoadmapTaskList: View {
    let tasks: [SpecDraftTask]
    var openTask: ((Int64) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(tasks.count) tasks").font(.system(size: 11, weight: .semibold)).foregroundStyle(Tokens.text2)
            ForEach(tasks) { task in
                if let taskId = task.taskId, let openTask {
                    Button { openTask(taskId) } label: { row(task) }
                        .buttonStyle(.plain)
                        .help("Open this task")
                        .accessibilityAddTraits(.isButton)
                } else {
                    row(task)
                }
            }
        }
        .accessibilityLabel("Roadmap tasks")
    }

    private func row(_ task: SpecDraftTask) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(task.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Tokens.text)
                Text(task.key).font(Tokens.mono(11)).foregroundStyle(Tokens.text3)
                Spacer(minLength: 4)
                if let status = task.status { RoadmapStatusPill(status: status, stage: task.stage) }
            }
            if !task.brief.isEmpty {
                Text(task.brief).font(.system(size: 12.5)).foregroundStyle(Tokens.text2).fixedSize(horizontal: false, vertical: true)
            }
            Label(dependsOnText(task), systemImage: task.dependsOn.isEmpty ? "play.circle" : "hourglass")
                .font(.system(size: 12)).foregroundStyle(Tokens.text2)
            if !task.workers.isEmpty {
                Text(task.workers.map(\.name).joined(separator: " · "))
                    .font(.system(size: 12)).foregroundStyle(Tokens.text3)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tokens.fill, in: .rect(cornerRadius: 10, style: .continuous))
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private func dependsOnText(_ task: SpecDraftTask) -> String {
        guard !task.dependsOn.isEmpty else { return "Starts right away" }
        let titles = task.dependsOn.map { key in tasks.first { $0.key == key }?.title ?? key }
        return "Depends on \(titles.joined(separator: ", "))"
    }
}

struct RoadmapStatusPill: View {
    let status: ChatStatus
    let stage: String?

    var body: some View {
        let color = MajorTaskRollup.stage(of: status).color
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(MajorTaskRollup.title(of: status)).fontWeight(.semibold).foregroundStyle(color)
            if let stage, !stage.isEmpty {
                Text("·").foregroundStyle(Tokens.text3)
                Text(stage).foregroundStyle(Tokens.text2).lineLimit(1)
            }
        }
        .font(.system(size: 11.5))
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .background(color.opacity(0.12), in: Capsule())
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(MajorTaskRollup.title(of: status))\(stage.map { ", \($0)" } ?? "")")
    }
}

struct DependentsConfirmationCard: View {
    let prompt: DependentsPrompt

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(prompt.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Tokens.text)
            Text(prompt.message).font(.system(size: 12.5)).foregroundStyle(Tokens.text2).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Text("Cancel").font(.system(size: 12.5, weight: .medium)).padding(.horizontal, 12).frame(height: 28)
                    .background(Tokens.fill, in: Capsule())
                Text(prompt.confirmTitle).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Tokens.stuck)
                    .padding(.horizontal, 12).frame(height: 28)
                    .background(Tokens.stuckBackground, in: Capsule())
            }
        }
        .padding(16)
        .frame(width: 420, alignment: .leading)
        .background(Tokens.raised, in: .rect(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Tokens.hair2))
    }
}
