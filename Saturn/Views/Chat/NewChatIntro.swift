import SaturnCore
import SaturnUI
import SwiftUI

struct NewRequestDeliveringSends: View {
    let delivering: [DeliveringSend]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                ForEach(delivering) { send in
                    RequestBubble(delivering: send)
                }
            }
            .frame(maxWidth: Tokens.Size.transcript)
            .frame(maxWidth: .infinity)
            .padding(EdgeInsets(top: 22, leading: 28, bottom: 16, trailing: 28))
        }
        .scrollIndicators(.never)
        .defaultScrollAnchor(.bottom)
        .followsBottom(of: delivering.map(\.id), jumpingOn: delivering.count, releasingOn: false)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct NewRequestIntro: View {
    @Environment(AppModel.self) private var model
    @Environment(DaemonWorkspace.self) private var workspace
    let project: Project

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("What should we build?")
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(Tokens.text)
            Text("Describe it in your own words. The Commander writes a spec for you to approve, then a Pilot starts the crew.")
                .font(.system(size: 15))
                .foregroundStyle(Tokens.text2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 10) {
                ForEach(NewChatStarter.allCases) { starter in
                    Button { model.composerPrefill = starter.prompt } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(starter.title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Tokens.text)
                            Text(starter.detail).font(.system(size: 12.5)).foregroundStyle(Tokens.text2).fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(Tokens.raised, in: .rect(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Tokens.hair2))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: Tokens.Size.transcript)
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

enum NewChatStarter: String, CaseIterable, Identifiable {
    case bug
    case feature
    case understand

    var id: Self { self }

    var title: String {
        switch self {
        case .bug: "Fix a bug"
        case .feature: "Build a feature"
        case .understand: "Understand the code"
        }
    }

    var detail: String {
        switch self {
        case .bug: "Say what goes wrong and how to see it."
        case .feature: "Describe what it should do and who it’s for."
        case .understand: "Ask how something works; nothing changes."
        }
    }

    var prompt: String {
        switch self {
        case .bug: "Fix a bug: "
        case .feature: "Build a feature: "
        case .understand: "Explain how "
        }
    }
}
