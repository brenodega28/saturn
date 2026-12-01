import SaturnCore
import SaturnUI
import SwiftUI

struct ModelPicker: View {
    let selection: String
    let onSelect: (String) -> Void
    var effort: Binding<LeadEffort>?

    init(selection: String, onSelect: @escaping (String) -> Void, effort: Binding<LeadEffort>? = nil) {
        self.selection = selection
        self.onSelect = onSelect
        self.effort = effort
    }

    var body: some View {
        Menu {
            ForEach(ModelCatalog.providers) { provider in
                Section(provider.title) {
                    if let custom = customSelection(in: provider) {
                        modelButton(custom, label: "\(custom.title) · \(custom.detail)")
                    }
                    ForEach(provider.models) { option in
                        modelButton(option, label: "\(option.title) · \(option.detail)")
                    }
                    if !provider.pinned.isEmpty {
                        Menu("Pinned versions") {
                            ForEach(provider.pinned) { option in
                                modelButton(option, label: option.title)
                            }
                        }
                    }
                }
            }
            if let effort {
                Section("Effort") {
                    ForEach(LeadEffort.allCases, id: \.self) { level in
                        Button {
                            effort.wrappedValue = level
                        } label: {
                            checkedLabel(level.title, isChecked: level == effort.wrappedValue)
                        }
                    }
                }
            }
        } label: {
            Text(labelText).foregroundStyle(Tokens.text)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
    }

    private var labelText: String {
        let title = ModelCatalog.option(for: selection)?.title ?? selection
        guard let effort else { return title }
        return "\(title) \(effort.wrappedValue.title)"
    }

    private func customSelection(in provider: ModelProvider) -> ModelOption? {
        guard ModelCatalog.option(for: selection) == nil, ModelCatalog.provider(for: selection)?.id == provider.id else { return nil }
        return ModelOption(id: selection, title: selection, detail: "From config", providerID: provider.id)
    }

    private func modelButton(_ option: ModelOption, label: String) -> some View {
        Button {
            onSelect(option.id)
        } label: {
            checkedLabel(label, isChecked: option.id == selection)
        }
    }

    @ViewBuilder
    private func checkedLabel(_ title: String, isChecked: Bool) -> some View {
        if isChecked { Label(title, systemImage: "checkmark") } else { Text(title) }
    }
}
