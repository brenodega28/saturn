import SaturnCore
import SaturnUI
import SwiftUI

@MainActor
enum ExplorerFixtures {
    static let now = Date()
    static let size = CGSize(width: 1280, height: 820)

    static func work(_ change: ExplorerItemWork.Change, status: ChatStatus = .running, stage: String = "Building") -> ExplorerItemWork {
        ExplorerItemWork(taskId: 142, title: "Refunds v2", status: status, stage: stage, change: change, at: now.addingTimeInterval(-3600))
    }

    static func page(about: String, stats: [(String, String)] = [], sections: [ExplorerPage.Section] = [], usedBy: [ExplorerPage.Use] = [], storedIn: ExplorerPage.StoredIn? = nil) -> ExplorerPage {
        ExplorerPage(about: about, stats: stats.map { ExplorerPage.Stat(k: $0.0, v: $0.1) }, sections: sections, usedBy: usedBy, storedIn: storedIn)
    }

    static func item(
        _ id: String, parent: String? = nil, part: String, level: ExplorerLevel, kind: String, label: String, tone: ExplorerTone,
        name: String, sub: String? = nil, path: String? = nil, line: Int? = nil, notes: String = "", about: String = "",
        stats: [(String, String)] = [], sections: [ExplorerPage.Section] = [], usedBy: [ExplorerPage.Use] = [], storedIn: ExplorerPage.StoredIn? = nil,
        links: [String] = [], work: [ExplorerItemWork] = []
    ) -> ExplorerItemInfo {
        ExplorerItemInfo(ExplorerItem(
            projectId: 1, id: id, parentId: parent, part: part, level: level, kind: kind, kindLabel: label, tone: tone, name: name, sub: sub,
            path: path, line: line, files: path.map { [$0] } ?? [], fileHashes: [:],
            notes: notes.isEmpty ? about : notes,
            page: page(about: about.isEmpty ? "\(name) in the \(part) part." : about, stats: stats, sections: sections, usedBy: usedBy, storedIn: storedIn),
            links: links.map { ExplorerLink(to: $0, label: nil) }, updatedAt: now.addingTimeInterval(-7200)
        ), work: work)
    }

    static let refundNotes = """
    A refund returns money for an order, in full or in part.

    ## Fields
    - `amount_cents` - what is refunded, never more than the order total
    - `reason` - a RefundReason, required
    - `status` - pending, issued or failed

    ```python
    Refund.objects.issue(order, amount_cents=1200, reason=reason)
    ```
    """

    static let refundPage = page(
        about: "Stores every refund issued against an order, with the reason and who approved it.",
        stats: [("Fields", "8"), ("Used by", "4"), ("Rows", "12.4k"), ("Indexes", "2")],
        sections: [
            ExplorerPage.Section(id: "fields", title: "Fields", kind: .table, columns: ["Field", "Type", "Notes"], rows: [
                ["amount_cents", "int", "Never above the order total"], ["reason", "FK RefundReason", "Required"],
                ["status", "enum", "pending, issued, failed"], ["issued_at", "datetime", "Set when the gateway confirms"],
            ], items: nil, text: nil),
            ExplorerPage.Section(id: "rules", title: "Rules", kind: .list, columns: nil, rows: nil, items: ["A refund cannot exceed what is left on the order", "Issuing a refund fires the refund_issued signal"], text: nil),
            ExplorerPage.Section(id: "usage", title: "Usage", kind: .code, columns: nil, rows: nil, items: nil, text: "Refund.objects.issue(order, amount_cents=1200, reason=reason)"),
        ],
        usedBy: [ExplorerPage.Use(itemId: "api/refunds/post", how: "creates refunds"), ExplorerPage.Use(itemId: "api/refunds/list", how: "lists them per order")],
        storedIn: ExplorerPage.StoredIn(name: "Postgres 16", detail: "table refunds_refund")
    )

    static var items: [ExplorerItemInfo] {
        var result = [
            item("api", part: "api", level: .root, kind: "root", label: "Django", tone: .neutral, name: "api", sub: "Django · 5 apps"),
            item("api/orders", parent: "api", part: "api", level: .group, kind: "group", label: "App", tone: .neutral, name: "orders"),
            item("api/refunds", parent: "api", part: "api", level: .group, kind: "group", label: "App", tone: .neutral, name: "refunds", notes: "Everything about giving money back: the Refund model, its routes and the signal that tells the worker.", about: "Everything about giving money back."),
            item("api/accounts", parent: "api", part: "api", level: .group, kind: "group", label: "App", tone: .neutral, name: "accounts"),
            item("api/catalog", parent: "api", part: "api", level: .group, kind: "group", label: "App", tone: .neutral, name: "catalog"),
            item("api/payments", parent: "api", part: "api", level: .group, kind: "group", label: "App", tone: .neutral, name: "payments"),
            item("api/orders/get", parent: "api/orders", part: "api", level: .item, kind: "route", label: "GET", tone: .accent, name: "/orders/<id>", path: "orders/views.py", line: 18, links: ["api/ext/db"]),
            item("api/orders/Order", parent: "api/orders", part: "api", level: .item, kind: "model", label: "model", tone: .done, name: "Order", path: "orders/models.py", line: 9, links: ["api/ext/db"]),
            item("api/refunds/Refund", parent: "api/refunds", part: "api", level: .item, kind: "model", label: "model", tone: .done, name: "Refund", sub: "refunds_refund", path: "refunds/models.py", line: 12, notes: refundNotes, about: refundPage.about, stats: refundPage.stats.map { ($0.k, $0.v) }, sections: refundPage.sections, usedBy: refundPage.usedBy, storedIn: refundPage.storedIn, links: ["api/ext/db"], work: [work(.changed)]),
            item("api/refunds/RefundReason", parent: "api/refunds", part: "api", level: .item, kind: "model", label: "model", tone: .done, name: "RefundReason", path: "refunds/models.py", line: 41, links: ["api/ext/db"], work: [work(.new)]),
            item("api/refunds/post", parent: "api/refunds", part: "api", level: .item, kind: "route", label: "POST", tone: .build, name: "/refunds", path: "refunds/views.py", line: 27, links: ["api/ext/web", "api/ext/db"], work: [work(.changed)]),
            item("api/refunds/list", parent: "api/refunds", part: "api", level: .item, kind: "route", label: "GET", tone: .accent, name: "/orders/<id>/refunds", path: "refunds/views.py", line: 63, links: ["api/ext/web"], work: [work(.new)]),
            item("api/refunds/signal", parent: "api/refunds", part: "api", level: .item, kind: "signal", label: "signal", tone: .need, name: "refund_issued", path: "refunds/signals.py", line: 5, links: ["api/ext/worker"]),
            item("api/accounts/me", parent: "api/accounts", part: "api", level: .item, kind: "route", label: "GET", tone: .accent, name: "/me", path: "accounts/views.py", line: 11, links: ["api/ext/web"]),
            item("api/catalog/Product", parent: "api/catalog", part: "api", level: .item, kind: "model", label: "model", tone: .done, name: "Product", path: "catalog/models.py", line: 7),
            item("api/payments/charge", parent: "api/payments", part: "api", level: .item, kind: "route", label: "POST", tone: .build, name: "/charges", path: "payments/views.py", line: 20),
            item("api/ext/web", part: "api", level: .external, kind: "external", label: "web", tone: .neutral, name: "web", sub: "Next.js · calls 9 routes"),
            item("api/ext/db", part: "api", level: .external, kind: "external", label: "db", tone: .neutral, name: "db", sub: "Postgres 16 · 10 tables"),
            item("api/ext/worker", part: "api", level: .external, kind: "external", label: "worker", tone: .neutral, name: "worker", sub: "Celery · 2 jobs"),

            item("web", part: "web", level: .root, kind: "root", label: "Next.js", tone: .neutral, name: "web", sub: "Next.js · 14 pages"),
            item("web/orders", parent: "web", part: "web", level: .group, kind: "group", label: "Area", tone: .neutral, name: "orders"),
            item("web/account", parent: "web", part: "web", level: .group, kind: "group", label: "Area", tone: .neutral, name: "account"),
            item("web/nav", parent: "web", part: "web", level: .group, kind: "group", label: "Area", tone: .neutral, name: "nav"),
            item("web/components", parent: "web", part: "web", level: .group, kind: "group", label: "Area", tone: .neutral, name: "components"),
            item("web/orders/page", parent: "web/orders", part: "web", level: .item, kind: "page", label: "page", tone: .accent, name: "/orders", path: "app/orders/page.tsx", line: 1, links: ["web/ext/api"]),
            item("web/orders/detail", parent: "web/orders", part: "web", level: .item, kind: "page", label: "page", tone: .accent, name: "/orders/[id]", path: "app/orders/[id]/page.tsx", line: 1, links: ["web/ext/api"], work: [work(.changed)]),
            item("web/orders/useOrder", parent: "web/orders", part: "web", level: .item, kind: "hook", label: "hook", tone: .review, name: "useOrder", path: "lib/useOrder.ts", line: 4, links: ["web/ext/api"]),
            item("web/account/page", parent: "web/account", part: "web", level: .item, kind: "page", label: "page", tone: .accent, name: "/account", path: "app/account/page.tsx", line: 1, links: ["web/ext/api"]),
            item("web/nav/Sidebar", parent: "web/nav", part: "web", level: .item, kind: "comp", label: "comp", tone: .neutral, name: "Sidebar", path: "components/Sidebar.tsx", line: 8),
            item("web/components/Button", parent: "web/components", part: "web", level: .item, kind: "comp", label: "comp", tone: .neutral, name: "Button", path: "components/Button.tsx", line: 3),
            item("web/ext/api", part: "web", level: .external, kind: "external", label: "api", tone: .neutral, name: "api", sub: "Django · 9 routes used"),
        ]
        result[2].page = refundGroupPage
        return result
    }

    static let refundGroupPage = page(about: "Everything about giving money back.", stats: [("Models", "2"), ("Routes", "2"), ("Signals", "1"), ("Tasks", "1")])

    static var snapshot: ExplorerSnapshotInfo {
        ExplorerSnapshotInfo(commit: "a1b2c3d", generatedAt: now.addingTimeInterval(-86400), model: "sonnet", baseHead: "a1b2c3d", outOfDate: false, items: items)
    }

    static var staleSnapshot: ExplorerSnapshotInfo {
        var stale = snapshot
        stale.baseHead = "e4f5a6b"
        stale.outOfDate = true
        return stale
    }

    static let emptySnapshot = ExplorerSnapshotInfo(commit: nil, generatedAt: nil, model: nil, baseHead: "a1b2c3d", outOfDate: false, items: [])

    static func run(error: String? = nil) -> LiveExplorerRun {
        LiveExplorerRun(phase: .writing, done: 14, total: 38, startedAt: now.addingTimeInterval(-90), error: error)
    }

    static var mappingRun: LiveExplorerRun {
        LiveExplorerRun(phase: .mapping, done: 14, total: 38, startedAt: now.addingTimeInterval(-90))
    }

    static var activityRun: LiveExplorerRun {
        let steps: [(String, String)] = [
            ("Bash", "git ls-files | head -200"),
            ("Grep", "class \\w+\\(models.Model\\)"),
            ("Read", "refunds/views.py"),
            ("Read", "refunds/urls.py"),
            ("Grep", "stripe\\."),
            ("Read", "payments/stripe_client.py"),
            ("Glob", "web/src/**/*.tsx"),
        ]
        let recent = steps.enumerated().map { index, step in
            ExplorerActivity(at: now.addingTimeInterval(Double(index - steps.count) * 4), tool: step.0, detail: step.1)
        }
        return LiveExplorerRun(phase: .mapping, done: 0, total: 1, startedAt: now.addingTimeInterval(-90), recent: recent)
    }

    static func view(_ snapshot: ExplorerSnapshotInfo?, run: LiveExplorerRun? = nil, _ ui: ExplorerUIState = ExplorerUIState()) -> some View {
        ExplorerView(snapshot: snapshot, run: run, initial: ui, animatesEntrance: false)
            .frame(width: size.width, height: size.height)
    }

    static func fixture(_ name: String, _ make: @escaping @MainActor () -> some View) -> ViewFixture {
        ViewFixture(view: "ExplorerView", name: name, size: size, make: make)
    }

    static let all: [ViewFixture] = [
        fixture("empty") { view(emptySnapshot) },
        fixture("generating") { view(nil, run: run()) },
        fixture("mapping") { view(nil, run: mappingRun) },
        fixture("mapping-activity") { view(nil, run: activityRun) },
        fixture("out-of-date") { view(staleSnapshot) },
        fixture("failed") { view(snapshot, run: run(error: "The model ran out of context while writing refunds/models.py.")) },
        fixture("graph-api") { view(snapshot, ExplorerUIState(part: "api", selectedID: nil)) },
        fixture("graph-web") { view(snapshot, ExplorerUIState(part: "web", selectedID: nil)) },
        fixture("popup-group") { view(snapshot, ExplorerUIState(part: "api", selectedID: "api/refunds", popupID: "api/refunds")) },
        fixture("popup-model") { view(snapshot, ExplorerUIState(part: "api", selectedID: "api/refunds/Refund", popupID: "api/refunds/Refund")) },
        fixture("details") { view(snapshot, ExplorerUIState(part: "api", selectedID: "api/refunds/Refund")) },
        fixture("full-page") { view(snapshot, ExplorerUIState(part: "api", selectedID: "api/refunds/Refund", fullPageID: "api/refunds/Refund")) },
    ] + realFixtures

    static func real(_ name: String) -> ExplorerSnapshotInfo {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("RealExplorer/\(name).json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(ExplorerSnapshotInfo.self, from: Data(contentsOf: url))
        } catch {
            fatalError("Couldn't load real Explorer snapshot \(name): \(error)")
        }
    }

    static let realFixtures: [ViewFixture] = [
        fixture("real-django-graph") { view(real("django"), ExplorerUIState(part: "orders", selectedID: nil)) },
        fixture("real-django-details") { view(real("django"), ExplorerUIState(part: "orders", selectedID: "orders/models/Order")) },
        fixture("real-django-full-page") { view(real("django"), ExplorerUIState(part: "orders", selectedID: "orders/views/order_list", fullPageID: "orders/views/order_list")) },
        fixture("real-django-out-of-date") { view(real("django-stale"), ExplorerUIState(part: "orders", selectedID: nil)) },
        fixture("real-nextjs-graph") { view(real("nextjs"), ExplorerUIState(part: "lib", selectedID: nil)) },
        fixture("real-nextjs-popup") { view(real("nextjs"), ExplorerUIState(part: "app", selectedID: "app/api/cart/POST", popupID: "app/api/cart/POST")) },
    ]
}
