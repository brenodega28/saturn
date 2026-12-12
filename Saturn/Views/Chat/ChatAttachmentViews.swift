import AppKit
import SaturnCore
import SaturnUI
import SwiftUI
import UniformTypeIdentifiers

struct ChatAttachmentDrop: ViewModifier {
    @Environment(AppModel.self) private var model
    @Binding var attachments: [ChatAttachment]
    @Binding var isTargeted: Bool
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        content
            .onDrop(of: [.fileURL, .image], isTargeted: $isTargeted, perform: drop)
            .overlay {
                if isTargeted {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Theme.accent.opacity(0.08))
                        .strokeBorder(Theme.accent, lineWidth: 2)
                        .overlay {
                            Label("Drop images to attach", systemImage: "photo.badge.plus")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.accent)
                        }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        guard !providers.isEmpty else { return false }
        Task { @MainActor in
            var added: [ChatAttachment] = []
            var problems: [String] = []
            for provider in providers {
                do {
                    if let attachment = try await Self.attachment(from: provider) {
                        added.append(attachment)
                    } else {
                        problems.append(ChatAttachmentError.notAnImage(provider.suggestedName ?? "The dropped item").localizedDescription)
                    }
                } catch {
                    problems.append(error.localizedDescription)
                }
            }
            attachments.append(contentsOf: added)
            if !problems.isEmpty {
                model.alert = AppAlert(title: added.isEmpty ? "Only images can be attached" : "Some items weren’t attached", message: problems.joined(separator: "\n"))
            }
        }
        return true
    }

    private static func attachment(from provider: NSItemProvider) async throws -> ChatAttachment? {
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            let data = try await loadData(provider, type: .fileURL)
            guard let url = URL(dataRepresentation: data, relativeTo: nil) else { return nil }
            let type = (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType) ?? UTType(filenameExtension: url.pathExtension)
            guard type?.conforms(to: .image) == true else { return nil }
            return try await Task.detached { try ChatAttachment.image(contentsOf: url) }.value
        }
        let imageTypes = provider.registeredTypeIdentifiers.compactMap(UTType.init).filter { $0.conforms(to: .image) }
        guard let type = ChatPasteboard.preferredImageTypes.first(where: imageTypes.contains) ?? imageTypes.first else { return nil }
        let data = try await loadData(provider, type: type)
        let name = (provider.suggestedName ?? "Dropped image") + "." + (type.preferredFilenameExtension ?? "png")
        return try await Task.detached { try ChatAttachment.image(data: data, fileName: name) }.value
    }

    private static func loadData(_ provider: NSItemProvider, type: UTType) async throws -> Data {
        let name = provider.suggestedName ?? "item"
        return try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadDataRepresentation(for: type) { data, error in
                if let data {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: error ?? ChatAttachmentError.unreadable(name))
                }
            }
        }
    }
}

struct ChatAttachmentStrip: View {
    @Binding var attachments: [ChatAttachment]

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(attachments) { attachment in
                    switch attachment {
                    case .image(let id, _, let fileName, let data):
                        PendingImage(id: id, data: data, name: fileName, onRemove: { remove(attachment) })
                    case .pastedText(_, _, let text):
                        PastedTextChip(label: attachment.label, text: text, onRemove: { remove(attachment) })
                    }
                }
            }
            .padding(.top, 6)
            .padding(.trailing, 6)
        }
        .scrollIndicators(.never)
    }

    private func remove(_ attachment: ChatAttachment) {
        attachments.removeAll { $0.id == attachment.id }
    }
}

struct PendingImage: View {
    let id: UUID
    let data: Data
    let name: String
    let onRemove: () -> Void
    @State private var image: NSImage?

    var body: some View {
        ImageAttachmentThumbnail(image: image, name: name, onRemove: onRemove)
            .task(id: id) { image = NSImage(data: data) }
    }
}

struct ImageAttachmentThumbnail: View {
    let image: NSImage?
    let name: String
    var size: CGFloat = 56
    var onRemove: (() -> Void)?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 18))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.fill)
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hairline))
        .overlay(alignment: .topTrailing) {
            if let onRemove {
                RemoveAttachmentButton(name: name, action: onRemove)
                    .offset(x: 6, y: -6)
            }
        }
        .help(name)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Image \(name)")
    }
}

struct PastedTextChip: View {
    let label: String
    let text: String
    var onRemove: (() -> Void)?
    @State private var isShowingText = false

    var body: some View {
        Button { isShowingText = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "doc.plaintext")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.secondaryText)
                    .accessibilityHidden(true)
                Text(label)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(Theme.fillRaised, in: .rect(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hairline))
        }
        .buttonStyle(.plain)
        .help("Show the pasted text")
        .accessibilityLabel(label)
        .accessibilityHint("Shows the full pasted text")
        .overlay(alignment: .topTrailing) {
            if let onRemove {
                RemoveAttachmentButton(name: label, action: onRemove)
                    .offset(x: 6, y: -6)
            }
        }
        .popover(isPresented: $isShowingText, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 8) {
                Text(label)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.secondaryText)
                ScrollView {
                    Text(text)
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(14)
            .frame(width: 520, height: 360)
        }
    }
}

struct RemoveAttachmentButton: View {
    let name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(Color(white: 0.32), in: Circle())
                .overlay(Circle().strokeBorder(Color.black.opacity(0.35)))
        }
        .buttonStyle(.plain)
        .help("Remove")
        .accessibilityLabel("Remove \(name)")
    }
}
