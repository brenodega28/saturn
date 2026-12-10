import SaturnCore
import SaturnUI
import SwiftUI

struct LegacyAgentNamesHint: View {
    @Environment(DaemonWorkspace.self) private var workspace
    let project: Project
    let files: [String]

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "character.cursor.ibeam")
                .foregroundStyle(Tokens.text2)
                .accessibilityHidden(true)
            Text("Uses old agent names")
                .font(.system(size: 13))
                .foregroundStyle(Tokens.text2)
                .help("Lead and global-lead still work. Updating renames them to General, Commander and Pilot in \(files.joined(separator: ", ")).")
            Spacer()
            Button("Update .saturn files") { workspace.updateAgentNames(in: project) }
                .buttonStyle(SecondaryPillStyle())
        }
        .padding(12)
        .background(Tokens.fill, in: .rect(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Uses old agent names")
    }
}
