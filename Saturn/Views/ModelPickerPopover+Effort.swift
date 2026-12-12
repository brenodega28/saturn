import SaturnCore
import SaturnUI
import SwiftUI

extension ModelPickerPopover {
    func effortColumn(_ effort: Binding<ChatEffort>) -> some View {
        let supportsEffort = ModelCatalog.supportsEffort(selection)
        let activeModelTitle = ModelCatalog.title(for: selection, in: providers)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("Effort")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Tokens.text2)
                Spacer(minLength: 4)
                Text(activeModelTitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Tokens.text3)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, 10)
            .frame(height: 38)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Tokens.hair).frame(height: 1)
            }

            if supportsEffort {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(ChatEffort.allCases, id: \.self) { level in
                        EffortOptionRow(
                            title: level.title,
                            isSelected: effort.wrappedValue == level,
                            isDefault: level == .medium
                        ) {
                            effort.wrappedValue = level
                            onDismiss()
                        }
                    }
                }
                .padding(6)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("No effort levels")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Tokens.text2)
                    Text("Effort is encoded in each Antigravity model.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Tokens.text3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 10)
                .padding(.top, 10)
            }

            Spacer(minLength: 0)
        }
        .frame(width: 164)
        .frame(maxHeight: .infinity)
        .background(Tokens.side.opacity(0.65))
        .overlay(alignment: .leading) {
            Rectangle().fill(Tokens.hair).frame(width: 1)
        }
    }
}
