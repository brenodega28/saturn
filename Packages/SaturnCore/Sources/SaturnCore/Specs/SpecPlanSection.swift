import Foundation

struct SpecPlanSection {
    var document: SpecDocument

    static let permissionLine = "Permission prompts for risky commands, such as deleting files, installing packages or using the network"

    var agentCount: Int { document.workers.count + 1 }

    var html: String {
        [workersBlock, totalBlock, remainingBlock, approveBlock].compactMap(\.self).joined(separator: "\n")
    }

    var remainingApprovals: [String] {
        let pipeline = DeliveryPipeline(crew: PipelineCrew(workers: document.workers))
        let checks = pipeline.checks.map { "\($0.displayTitle): may send the work back to the builders, up to \(Pipeline.maxRounds) rounds" }
        return [
            "The plan: goes straight to build with the approved workers and models; a plan beyond them is sent back to the Pilot, who asks you",
            "Gates: you decide on blocking findings",
        ] + checks + [
            "You approve the finished work, then it joins the project’s merge queue",
            Self.permissionLine,
        ]
    }

    private var workersBlock: String {
        guard !document.workers.isEmpty else { return "<p>No workers listed yet.</p>" }
        let rows = document.workers.map { worker in
            let cells = [
                SpecPageRenderer.escape(worker.role),
                "<strong>\(SpecPageRenderer.escape(worker.name))</strong>",
                worker.reason.map(SpecPageRenderer.inline) ?? "",
                worker.skills.map { "<code>\(SpecPageRenderer.escape($0))</code>" }.joined(separator: " "),
                worker.model.map(SpecPageRenderer.escape) ?? "",
                worker.modelReason.map(SpecPageRenderer.inline) ?? "",
            ]
            return "<tr>" + cells.map { "<td>\($0)</td>" }.joined() + "</tr>"
        }
        return """
            <div class="table"><table class="workers">
            <thead><tr><th>Role</th><th>Name</th><th>Reason</th><th>Skills</th><th>Model</th><th>Why this model</th></tr></thead>
            <tbody>
            \(rows.joined(separator: "\n"))
            </tbody>
            </table></div>
            """
    }

    private var totalBlock: String {
        let workers = document.workers.count
        return "<p class=\"total\"><strong>\(agentCount) agent\(agentCount == 1 ? "" : "s") total</strong> (the Pilot and \(workers) worker\(workers == 1 ? "" : "s"))</p>"
    }

    private var remainingBlock: String {
        "<h3>Approvals after you start</h3>\n" + SpecPageRenderer.list(remainingApprovals)
    }

    private var approveBlock: String? {
        guard document.status == .draft || document.status == .rejected else { return nil }
        let id = SpecFeedback.approveID
        let action = "if(window.lavish){window.lavish.queuePrompt('approve',{element:this,selector:'#\(id)',tag:'button',text:'Approve &amp; start'});window.lavish.sendQueuedPrompts();this.disabled=true;this.textContent='Starting…'}"
        return """
            <div class="approve"><button id="\(id)" type="button" onclick="\(action)">Approve &amp; start</button><span class="hint">Approves this spec and its \(agentCount) agents, and starts the run.</span></div>
            """
    }
}
