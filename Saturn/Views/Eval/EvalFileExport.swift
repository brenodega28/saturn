#if DEBUG
import AppKit
import Foundation
import UniformTypeIdentifiers

@MainActor
enum EvalFileExport {
    static func saveHTML(_ html: String, suggestedName: String) throws -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.html]
        panel.nameFieldStringValue = suggestedName
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        try Data(html.utf8).write(to: url, options: .atomic)
        return url
    }
}
#endif
