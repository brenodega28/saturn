import SaturnCore
import SaturnUI
import SwiftUI

struct SentAttachment {
    enum Content {
        case imageFile(URL)
        case imageData(Data)
        case pastedText(String)
    }

    let label: String
    let content: Content

    init(_ stored: StoredChatAttachment) {
        label = stored.label
        switch stored {
        case .image(_, _, _, let path): content = .imageFile(URL(fileURLWithPath: path))
        case .pastedText(_, _, let text): content = .pastedText(text)
        }
    }

    init(_ attachment: ChatAttachment) {
        label = attachment.label
        switch attachment {
        case .image(_, _, _, let data): content = .imageData(data)
        case .pastedText(_, _, let text): content = .pastedText(text)
        }
    }
}

struct SentAttachments: View {
    let attachments: [SentAttachment]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(attachments.enumerated()), id: \.offset) { _, attachment in
                switch attachment.content {
                case .imageFile(let url):
                    SentImage(source: .imageFile(url), name: attachment.label)
                case .imageData(let data):
                    SentImage(source: .imageData(data), name: attachment.label)
                case .pastedText(let text):
                    PastedTextChip(label: attachment.label, text: text)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("You attached \(attachments.map(\.label).joined(separator: ", "))")
    }
}

struct SentImage: View {
    enum Source: Hashable {
        case imageFile(URL)
        case imageData(Data)
    }

    let source: Source
    let name: String
    @State private var image: NSImage?

    var body: some View {
        ImageAttachmentThumbnail(image: image, name: name, size: 120)
            .task(id: source) {
                switch source {
                case .imageFile(let url): image = NSImage(contentsOf: url)
                case .imageData(let data): image = NSImage(data: data)
                }
            }
    }
}
