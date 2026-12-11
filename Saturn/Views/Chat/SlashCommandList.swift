import SaturnCore
import SaturnUI
import SwiftUI

struct SlashCommand: Identifiable, Hashable {
    let id: String
    let title: String
    let description: String

    static let onboarding = SlashCommand(id: "onboarding", title: "/onboarding", description: "Rerun project onboarding with the Commander")
    static let clear = SlashCommand(id: "clear", title: "/clear", description: "Start this chat fresh; old messages move to Cleared history")
    static let hostCommands = [onboarding, clear]

    static var all: [SlashCommand] {
        hostCommands + ChatCommand.allCases.map { SlashCommand(id: $0.rawValue, title: $0.name, description: $0.summary) }
    }

    static func suggestions(for text: String, in chat: Chat? = nil) -> [SlashCommand] {
        guard text.hasPrefix("/"), !text.contains(where: \.isWhitespace) else { return [] }
        let typed = text.lowercased()
        return all.filter { $0.title.hasPrefix(typed) && ($0 != clear || chat?.canClear == true) }
    }

    static func hostCommand(in text: String, attachments: [ChatAttachment] = []) -> SlashCommand? {
        guard attachments.isEmpty else { return nil }
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return hostCommands.first { $0.title == typed }
    }

    var filled: String { title + " " }
}

struct SlashCommandList: View {
    let commands: [SlashCommand]
    let selected: Int
    let pick: (SlashCommand) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Commands")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Tokens.text2)
                .padding(EdgeInsets(top: 6, leading: 10, bottom: 4, trailing: 10))
            ForEach(Array(commands.enumerated()), id: \.element.id) { index, command in
                Button { pick(command) } label: {
                    HStack(spacing: 10) {
                        Text(command.title).font(Tokens.mono(12.5)).foregroundStyle(Tokens.text)
                        Text(command.description).font(.system(size: 12)).foregroundStyle(Tokens.text2)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(index == selected ? Tokens.hover : .clear, in: .rect(cornerRadius: 6, style: .continuous))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(index == selected ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Tokens.menu, in: .rect(cornerRadius: Tokens.Radius.popover, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.popover, style: .continuous).strokeBorder(Tokens.hair2))
        .frame(maxWidth: 520, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Commands")
    }
}
