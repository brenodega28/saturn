import SaturnCore
import SaturnUI
import SwiftUI

struct ModelPicker: View {
    @Environment(AppModel.self) private var appModel: AppModel?
    let selection: String
    let onSelect: (String) -> Void
    var effort: Binding<LeadEffort>?
    var customProviders: [ModelProvider]?
    var defaultOptionTitle: String?
    var popoverEdge: Edge

    @State private var isOpen = false
    @State private var isHovered = false

    init(
        selection: String,
        onSelect: @escaping (String) -> Void,
        effort: Binding<LeadEffort>? = nil,
        providers: [ModelProvider]? = nil,
        defaultOptionTitle: String? = nil,
        popoverEdge: Edge = .bottom
    ) {
        self.selection = selection
        self.onSelect = onSelect
        self.effort = effort
        self.customProviders = providers
        self.defaultOptionTitle = defaultOptionTitle
        self.popoverEdge = popoverEdge
    }

    private var providers: [ModelProvider] {
        customProviders ?? appModel?.modelProviders ?? ModelCatalog.providers
    }

    private var activeProviderID: String? {
        guard !selection.isEmpty else { return nil }
        return ModelCatalog.provider(for: selection, in: providers)?.id
            ?? ModelCatalog.agentProvider(for: selection).rawValue
    }

    private var titleText: String {
        if selection.isEmpty, let defaultOptionTitle {
            return defaultOptionTitle
        }
        return ModelCatalog.title(for: selection, in: providers)
    }

    private var effortSuffix: String? {
        guard let effort, !selection.isEmpty, ModelCatalog.supportsEffort(selection) else { return nil }
        return effort.wrappedValue.title
    }

    var body: some View {
        Button {
            isOpen.toggle()
        } label: {
            HStack(spacing: 5) {
                if let activeProviderID {
                    ProviderIcon(providerID: activeProviderID, size: 14)
                }
                Text(titleText)
                    .foregroundStyle(Tokens.text)
                    .lineLimit(1)
                if let effortSuffix {
                    Text(effortSuffix)
                        .foregroundStyle(Tokens.text2)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(Tokens.text3)
                    .padding(.leading, 1)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(isOpen || isHovered ? Tokens.hover : .clear, in: .rect(cornerRadius: 6, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { isHovered = $0 }
        .accessibilityLabel(accessibilityTitle)
        .accessibilityIdentifier("model-picker-trigger")
        .popover(isPresented: $isOpen, arrowEdge: popoverEdge) {
            ModelPickerPopover(
                selection: selection,
                providers: providers,
                onSelect: onSelect,
                effort: effort,
                defaultOptionTitle: defaultOptionTitle,
                onDismiss: { isOpen = false }
            )
        }
    }

    private var accessibilityTitle: String {
        if let effortSuffix {
            return "Model: \(titleText), effort \(effortSuffix)"
        }
        return "Model: \(titleText)"
    }
}
