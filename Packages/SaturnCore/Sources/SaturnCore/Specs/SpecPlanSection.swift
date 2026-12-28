import Foundation

struct SpecPlanSection {
    var document: SpecDocument

    static let permissionLine = "Permission prompts for risky commands, such as deleting files, installing packages or using the network"

    var agentCount: Int {
        document.isRoadmap ? document.tasks.reduce(0) { $0 + $1.workers.count + 1 } : document.workers.count + 1
    }

    var workerCount: Int {
        document.isRoadmap ? document.tasks.reduce(0) { $0 + $1.workers.count } : document.workers.count
    }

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
        if document.isRoadmap {
            return "<p>This roadmap creates \(document.tasks.count) tasks. Each task under Tasks lists its own workers and the tasks it waits on.</p>"
        }
        return Self.workersTable(document.workers)
    }

    static func workersTable(_ workers: [SpecWorker]) -> String {
        guard !workers.isEmpty else { return "<p>No workers listed yet.</p>" }
        let rows = workers.map { worker in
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
        let workers = workerCount
        let pilots = document.isRoadmap ? "a Pilot per task" : "the Pilot"
        return "<p class=\"total\"><strong>\(agentCount) agent\(agentCount == 1 ? "" : "s") total</strong> (\(pilots) and \(workers) worker\(workers == 1 ? "" : "s"))</p>"
    }

    private var remainingBlock: String {
        "<h3>Approvals after you start</h3>\n" + SpecPageRenderer.list(remainingApprovals)
    }

    private var approveHint: String {
        guard document.isRoadmap else { return "Approves this spec and its \(agentCount) agents, and starts the run." }
        return "Approves this roadmap and its \(agentCount) agents, creates its \(document.tasks.count) tasks and starts the ones that wait on nothing."
    }

    private var approveBlock: String? {
        guard document.status == .draft || document.status == .rejected else { return nil }
        let id = SpecFeedback.approveID
        let action = "if(window.lavish){window.lavish.queuePrompt('approve',{element:this,selector:'#\(id)',tag:'button',text:'Approve &amp; start'});window.lavish.sendQueuedPrompts();this.disabled=true;this.textContent='Starting…'}"
        return """
            <div class="approve"><button id="\(id)" type="button" onclick="\(action)">Approve &amp; start</button><span class="hint">\(approveHint)</span></div>
            """
    }
}
