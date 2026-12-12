import Testing
@testable import SaturnCore

@MainActor
struct ChatGuideTests {
    static let pilotTools: Set<HandoffTool> = [.proposeRun, .draftSpec, .messageAgent, .askHuman, .setChatStatus, .replySpec, .resolveRunHold, .postRepoRating]

    @Test func aPilotsGuideNamesEveryToolItHas() {
        let guide = AgentRuntime.chatGuide(Self.pilotTools)
        for tool in [HandoffTool.proposeRun, .draftSpec, .messageAgent, .askHuman, .resolveRunHold, .postRepoRating] {
            #expect(guide.contains(tool.qualifiedName), "\(tool)")
        }
        #expect(!guide.contains(HandoffTool.openWorktree.qualifiedName))
    }

    @Test func theGuideLeavesOutToolsTheAgentLacks() {
        let guide = AgentRuntime.chatGuide([.draftSpec, .askHuman])
        #expect(guide.hasPrefix("# Chatting with the user"))
        #expect(guide.contains(HandoffTool.draftSpec.qualifiedName))
        for tool in [HandoffTool.proposeRun, .messageAgent, .resolveRunHold, .postRepoRating, .openWorktree] {
            #expect(!guide.contains(tool.qualifiedName), "\(tool)")
        }
    }

    @Test func aReadOnlyOwnerLearnsToOpenAWorktree() {
        let guide = AgentRuntime.chatGuide(Self.pilotTools.union([.openWorktree]))
        #expect(guide.contains("after opening your own worktree with `\(HandoffTool.openWorktree.qualifiedName)`"))
        #expect(guide.contains("(for example `\(HandoffTool.openWorktree.qualifiedName)` and allowed commands)"))
    }
}
