import SaturnCore
import SaturnUI
import SwiftUI
import UniformTypeIdentifiers

struct PageTabStrip: View {
    static let height: CGFloat = 46

    @Environment(AppModel.self) private var model
    let isNarrow: Bool
    @State private var dragged: UUID?
    @State private var isNewPageMenuOpen = false

    var body: some View {
        let summaries = model.chatSummaries()
        let stages = Dictionary((summaries.open + summaries.closed).map { ($0.id, $0.stage) }, uniquingKeysWith: { first, _ in first })
        HStack(alignment: .bottom, spacing: 4) {
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(model.pages.pages) { page in
                    PageTab(page: page, workspace: model.workspace(of: page.kind), stage: page.kind.chatID.flatMap { chatID in page.kind.daemon.flatMap { stages["\($0.uuidString)-\(chatID)"] } })
                        .onDrag {
                            dragged = page.id
                            return NSItemProvider(object: page.id.uuidString as NSString)
                        }
                        .onDrop(of: [.text], delegate: PageTabDrop(target: page.id, dragged: $dragged, pages: model.pages))
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Pages")
            newPageButton
                .frame(height: 38)
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                if isNarrow, let page = model.activePage, let workspace = model.workspace(of: page.kind),
                   let chat = workspace.sideBarChat(for: page.kind), let project = workspace.project(withID: chat.projectId) {
                    ChatCardPill(project: project, chat: chat).environment(workspace).actionTracker(workspace)
                }
                sideBarToggle
            }
            .frame(height: 38)
        }
        .padding(.horizontal, 10)
        .frame(height: Self.height, alignment: .bottom)
        .background(Tokens.side)
        .background(alignment: .bottom) { Rectangle().fill(Tokens.hair2).frame(height: 1) }
        .zIndex(1)
    }

    private var newPageButton: some View {
        Button { isNewPageMenuOpen.toggle() } label: {
            Image(systemName: "plus")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Tokens.text2)
                .frame(width: 30, height: 30)
                .background(isNewPageMenuOpen ? Tokens.selection : .clear, in: .rect(cornerRadius: 8, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("New page")
        .accessibilityLabel("New page")
        .popover(isPresented: $isNewPageMenuOpen, arrowEdge: .bottom) {
            NewPageMenu { isNewPageMenuOpen = false }
        }
    }

    private var sideBarToggle: some View {
        @Bindable var pages = model.pages
        let label = pages.isSideBarOpen ? "Hide side bar" : "Show side bar"
        return Button { pages.isSideBarOpen.toggle() } label: {
            Image(systemName: "sidebar.right")
                .font(.system(size: 14))
                .foregroundStyle(Tokens.text2)
                .frame(width: 30, height: 30)
                .background(pages.isSideBarOpen && !isNarrow ? Tokens.selection : .clear, in: .rect(cornerRadius: 8, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("\(label) (⌥⌘0)")
        .accessibilityLabel(label)
        .accessibilityValue(pages.isSideBarOpen ? "shown" : "hidden")
    }
}

private struct PageTab: View {
    static let maxWidth: CGFloat = 250

    @Environment(AppModel.self) private var model
    let page: MainPage
    let workspace: DaemonWorkspace?
    let stage: ChatStage?

    var body: some View {
        let title = model.title(of: page.kind)
        PageTabBar(
            title: title,
            helpText: workspace.map { $0.isRemote ? "\(title) · \($0.displayName)" : title } ?? title,
            accessibilityTitle: accessibilityTitle(title),
            isActive: model.pages.activeID == page.id,
            focus: { model.pages.focus(page.id) },
            close: { model.pages.close(page.id) }
        ) { icon }
        .contextMenu { menu }
    }

    @ViewBuilder
    private var icon: some View {
        switch page.kind {
        case .chat:
            StageDot(stage: stage).accessibilityHidden(true)
        case .newChat:
            StageDot(stage: nil).accessibilityHidden(true)
        case .project(let ref, _):
            if let project = workspace?.project(withID: ref.id) { ProjectTile(project: project, size: 16) }
        case .machine:
            Image(systemName: workspace?.systemImage ?? "laptopcomputer")
                .font(.system(size: 12.5))
                .frame(width: 16)
                .accessibilityHidden(true)
        default:
            Image(systemName: Self.symbol(for: page.kind))
                .font(.system(size: 12.5))
                .frame(width: 16)
                .accessibilityHidden(true)
        }
    }

    private func accessibilityTitle(_ title: String) -> String {
        switch page.kind {
        case .chat, .newChat: "\(stage?.title ?? "New chat"), \(title)"
        default: title
        }
    }

    @ViewBuilder
    private var menu: some View {
        Button("Close") { model.pages.close(page.id) }
        Button("Close Others") { model.pages.closeOthers(page.id) }
            .disabled(model.pages.pages.count < 2)
        if let chatID = page.kind.chatID, let workspace, let chat = try? workspace.database.task(id: chatID) {
            Divider()
            ChatRowMenu(chat: chat, rename: {}).environment(workspace).actionTracker(workspace)
        }
        if let draftID = page.kind.draftID, let workspace, let draft = workspace.draftStore.newDraft(id: draftID) {
            Divider()
            Button("Delete draft", role: .destructive) { workspace.deleteDraft(draft) }
        }
    }

    static func symbol(for kind: MainPageKind) -> String {
        switch kind {
        case .chat, .newChat: "bubble.left"
        case .terminal, .machineTerminal: "terminal"
        case .machine: "laptopcomputer"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .tool(let tool, _): tool.systemImage
        case .project: "folder"
        case .run: "point.3.connected.trianglepath.dotted"
        case .agent: "person"
        case .spec: "doc.text"
        case .explorer: "point.3.filled.connected.trianglepath.dotted"
        }
    }
}

struct PageTabBar<Icon: View>: View {
    static var maxWidth: CGFloat { 250 }

    let title: String
    let helpText: String
    let accessibilityTitle: String
    let isActive: Bool
    let focus: () -> Void
    let close: () -> Void
    @ViewBuilder let icon: Icon
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 4) {
            Button(action: focus) {
                HStack(spacing: 8) {
                    icon
                    Text(title)
                        .font(.system(size: 13, weight: isActive ? .semibold : .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(helpText)
            .accessibilityLabel(accessibilityTitle)
            .accessibilityAddTraits(isActive ? [.isSelected, .isButton] : .isButton)
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(Tokens.text2)
                    .frame(width: 22, height: 22)
                    .background(isHovered ? Tokens.hover : .clear, in: .rect(cornerRadius: 6, style: .continuous))
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .opacity(isActive ? 1 : 0.6)
            .help("Close tab (⌘W)")
            .accessibilityLabel("Close \(title)")
        }
        .foregroundStyle(isActive ? Tokens.text : Tokens.text2)
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(height: 38)
        .frame(maxWidth: Self.maxWidth, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(isActive ? Tokens.window : Tokens.fill, in: TopRoundedRectangle(radius: 10))
        .overlay(alignment: .top) { if isActive { Rectangle().fill(Tokens.accent).frame(height: 2) } }
        .clipShape(TopRoundedRectangle(radius: 10))
        .overlay { if isActive { TabOutline(radius: 10).stroke(Tokens.hair2) } }
        .offset(y: 1)
        .zIndex(isActive ? 1 : 0)
        .onHover { isHovered = $0 }
    }
}

private struct StageDot: View {
    let stage: ChatStage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var pulses: Bool {
        !reduceMotion && (stage == .building || stage == .inReview)
    }

    var body: some View {
        ZStack {
            if pulses {
                halo.phaseAnimator([false, true]) { content, isExpanded in
                    content
                        .scaleEffect(isExpanded ? 1.15 : 0.6)
                        .opacity(isExpanded ? 0.25 : 0.9)
                } animation: { _ in .easeInOut(duration: 1.8) }
            } else {
                halo
            }
            Circle()
                .fill(stage?.color ?? Tokens.idle)
                .frame(width: 8, height: 8)
        }
        .frame(width: 14, height: 14)
        .id(stage)
        .accessibilityLabel(stage?.title ?? "New chat")
    }

    private var halo: some View {
        Circle().fill(stage?.background ?? Tokens.fill)
    }
}

private struct PageTabDrop: DropDelegate {
    let target: UUID
    @Binding var dragged: UUID?
    let pages: MainPages

    func dropEntered(info: DropInfo) {
        guard let dragged, dragged != target else { return }
        withAnimation(.easeOut(duration: 0.15)) { pages.move(dragged, before: target) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        dragged = nil
        return true
    }
}

private struct NewPageMenu: View {
    @Environment(AppModel.self) private var model
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            item("New chat", symbol: "square.and.pencil", key: "⌘N") { model.requestNewChat() }
            item("New terminal", symbol: "terminal", key: "⌃`") { model.openTerminal() }
            item("Open file…", symbol: "chevron.left.forwardslash.chevron.right", key: "⌘P") { model.openFileFinder() }
        }
        .padding(5)
        .frame(width: 230)
    }

    private func item(_ title: String, symbol: String, key: String, action: @escaping () -> Void) -> some View {
        NewPageMenuItem(title: title, symbol: symbol, key: key) {
            dismiss()
            action()
        }
        .disabled(model.currentProject == nil)
    }
}

private struct NewPageMenuItem: View {
    let title: String
    let symbol: String
    let key: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 12.5)).frame(width: 16).opacity(0.85)
                Text(title).frame(maxWidth: .infinity, alignment: .leading)
                Text(key).font(.system(size: 12)).foregroundStyle(Tokens.text3)
            }
            .font(.system(size: 13))
            .foregroundStyle(Tokens.text)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(isHovered ? Tokens.selection : .clear, in: .rect(cornerRadius: 7, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
