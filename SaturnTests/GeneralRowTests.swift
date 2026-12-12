import AppKit
import SaturnCore
import SaturnUI
import SwiftUI
import Testing
@testable import Saturn

@MainActor
struct GeneralRowTests {
    let renderer = HostCapabilitiesViewTests()

    func chat(archived: Bool) -> Chat {
        Chat(
            id: 7, projectId: 1, title: "Commander", body: "", source: .chat, status: .incoming,
            closedAt: archived ? .now : nil, closeReason: archived ? .archived : nil, createdAt: .now, updatedAt: .now
        )
    }

    @Test func theRowReadsGeneralAllProjects() {
        #expect(GeneralRow.title == "General")
        #expect(GeneralRow.subtitle == "All projects")
    }

    @Test func ensuresTheGeneralOnlyForAReadyLocalWorkspaceWithoutOne() {
        func decide(remote: Bool = false, connected: Bool = true, upgrade: Bool = false, has: Bool = false) -> Bool {
            DaemonWorkspace.shouldEnsureGeneralChat(isRemote: remote, isConnected: connected, needsUpgrade: upgrade, hasGlobalProject: has)
        }
        #expect(decide())
        #expect(!decide(remote: true))
        #expect(!decide(connected: false))
        #expect(!decide(upgrade: true))
        #expect(!decide(has: true))
    }

    @Test func taskParentLinkNamesTheGeneral() {
        #expect(TaskParentLink.label(of: chat(archived: false), global: true) == "General · All projects")
        #expect(TaskParentLink.label(of: chat(archived: true), global: true) == "General · All projects (history)")
        #expect(TaskParentLink.label(of: chat(archived: false), global: false) == "Commander")
    }

    @Test func rendersTheSidebarRowAndGlobalSpecCardInLightAndDark() throws {
        for scheme in [ColorScheme.light, .dark] {
            let name = scheme == .dark ? "dark" : "light"
            let sidebar = try #require(renderer.render(SidebarPreview().frame(width: 260), scheme: scheme))
            renderer.saveScreenshot(sidebar, name: "general-sidebar-\(name)")
            let card = try #require(renderer.render(GlobalSpecCardPreview().frame(width: 420), scheme: scheme))
            renderer.saveScreenshot(card, name: "global-spec-card-\(name)")
        }
    }
}

private struct SidebarPreview: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CommanderRowLabel(title: GeneralRow.title, subtitle: GeneralRow.subtitle, badge: .needsYou)
                .background(Tokens.selection, in: .rect(cornerRadius: 9, style: .continuous))
            HStack(spacing: 6) {
                ForEach(["All", "saturn", "perigee"], id: \.self) { name in
                    Text(name).font(.system(size: 12)).padding(.horizontal, 8).frame(height: 22).background(Tokens.fill, in: Capsule())
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                CommanderRowLabel(title: "saturn", subtitle: "Local", badge: .readyToMerge)
                CommanderRowLabel(title: "perigee", subtitle: "Local", badge: .none)
            }
            Text("Needs you").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Tokens.need).padding(.horizontal, 10)
            HStack(spacing: 5) {
                Image(systemName: "arrow.turn.left.up").font(.system(size: 10, weight: .semibold))
                Text("from").foregroundStyle(Tokens.text2)
                Text(TaskParentLink.label(of: Chat(projectId: 1, title: "Commander", body: "", source: .chat, status: .incoming, createdAt: .now, updatedAt: .now), global: true))
                    .foregroundStyle(Tokens.link)
            }
            .font(.system(size: 12))
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(Tokens.fill, in: Capsule())
        }
        .padding(10)
        .background(Tokens.side)
    }
}

private struct GlobalSpecCardPreview: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label("Spec", systemImage: "doc.text").font(.system(size: 12, weight: .semibold)).foregroundStyle(Tokens.text2)
                Text("v1").font(.system(size: 12)).foregroundStyle(Tokens.text2)
                Spacer(minLength: 0)
                Text("Needs approval").font(.system(size: 12, weight: .semibold)).foregroundStyle(Tokens.need)
            }
            Text("Dark mode toggle").font(.system(size: 14, weight: .semibold)).foregroundStyle(Tokens.text)
            SpecTargetLabel(project: "perigee")
            Text("3 acceptance criteria").font(.system(size: 12.5)).foregroundStyle(Theme.secondaryText)
            HStack(spacing: 8) {
                Text("Open spec").font(.system(size: 12.5, weight: .medium)).padding(.horizontal, 10).frame(height: 26).background(Tokens.fill, in: Capsule())
                Text("Approve & start").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white).padding(.horizontal, 10).frame(height: 26).background(Tokens.accent, in: Capsule())
            }
        }
        .padding(14)
        .background(Tokens.raised, in: .rect(cornerRadius: 12, style: .continuous))
    }
}
