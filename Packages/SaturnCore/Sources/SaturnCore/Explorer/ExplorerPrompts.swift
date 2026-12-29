import Foundation

enum ExplorerPrompts {
    static let mapMarker = "SATURN EXPLORER MAP"
    static let writeMarker = "SATURN EXPLORER PAGES"

    static func map(commit: String, previous: [ExplorerMapEntry] = []) -> String {
        """
        \(mapMarker)
        You are mapping this repository (checked out at commit \(commit)) for a code explorer. \
        Use only Read, Grep and Glob. Do not edit, create or delete anything.

        Split the codebase into parts (top-level areas such as an app, a service or a package), \
        groups inside each part (folders or modules), items inside groups (the important types, screens, \
        endpoints, tables, jobs, commands…) and externals (third-party services, APIs or databases the code talks to). \
        Choose the kinds and groups that fit this codebase; there is no fixed list.

        Reply with one JSON object and nothing else, in this exact shape:
        {"items": [{
          "id": "api/refunds/Refund",      // stable slash path, unique; a child's id starts with its parent's id
          "parentId": "api/refunds",       // null for a part (level root) and for externals
          "part": "api",                   // id of the part this belongs to (its own id for a root)
          "level": "root" | "group" | "item" | "external",
          "kind": "model",                 // short lowercase kind you choose
          "kindLabel": "Model",            // how the kind is shown
          "tone": "accent" | "build" | "done" | "review" | "need" | "neutral",
          "name": "Refund",
          "sub": "One line on what it is",  // optional
          "path": "api/refunds/Refund.swift", // optional: main file or folder
          "line": 12,                      // optional: line where it is defined
          "files": ["api/refunds/Refund.swift"], // repo-relative files that define it; [] for parts, groups and externals unless they own files
          "links": [{"to": "db/refunds", "label": "stored in"}] // other ids it uses or talks to
        }]}
        Keep ids stable across runs: derive them from paths and names, never from counters.
        \(previousSection(previous))
        """
    }

    static func previousSection(_ previous: [ExplorerMapEntry]) -> String {
        guard !previous.isEmpty else { return "" }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let json = (try? encoder.encode(previous)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
        return """

        The previous map of this repository follows. Reuse it: keep every id, parentId, part, kind, name, path, \
        links and files list exactly as it is for anything that still exists and still fits. Only add entries for new \
        code, drop entries whose code is gone, and change an entry when the code it describes changed shape \
        (for example a file moved or a definition was renamed). Do not regroup or rename for style.
        Previous map (JSON):
        \(json)
        """
    }

    static func write(items: [ExplorerMapEntry], map: [ExplorerMapEntry]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let requested = (try? encoder.encode(items)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
        let outline = map.map { "\($0.id) (\($0.kindLabel))" }.joined(separator: "\n")
        return """
        \(writeMarker)
        You are writing explorer pages for items of this repository. Use only Read, Grep and Glob \
        to read their files. Do not edit, create or delete anything.

        Items to write (JSON):
        \(requested)

        Every id in the explorer, for usedBy:
        \(outline)

        Reply with one JSON object and nothing else, with exactly one entry per requested id:
        {"items": [{
          "id": "api/refunds/Refund",
          "notes": "Markdown: what it does, how it works, gotchas. A few short paragraphs.",
          "page": {
            "about": "One or two plain sentences.",
            "stats": [{"k": "Fields", "v": "6"}],
            "sections": [
              {"id": "fields", "title": "Fields", "kind": "table", "columns": ["Name", "Type"], "rows": [["amount", "Money"]]},
              {"id": "rules", "title": "Rules", "kind": "list", "items": ["Refunds never exceed the charge"]},
              {"id": "flow", "title": "Flow", "kind": "text", "text": "Plain text"},
              {"id": "example", "title": "Example", "kind": "code", "text": "let r = Refund(...)"}
            ],
            "usedBy": [{"itemId": "api/refunds/RefundService", "how": "creates refunds"}],
            "storedIn": {"name": "refunds table", "detail": "Postgres"}
          }
        }]}
        Omit storedIn when it is not stored. usedBy may only name ids from the list above.
        """
    }
}
