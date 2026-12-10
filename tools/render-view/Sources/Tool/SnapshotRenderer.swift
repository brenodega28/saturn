import AppKit
import SaturnUI
import SwiftUI

@MainActor
struct SnapshotRenderer {
    let size: CGSize
    let scale: CGFloat

    func png(of view: AnyView, scheme: ColorScheme) throws -> Data {
        let appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)!
        let root = view
            .frame(width: size.width, height: size.height)
            .background(Tokens.window)
            .environment(\.colorScheme, scheme)
        let host = NSHostingView(rootView: root)
        host.appearance = appearance
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { throw RenderError.bitmap }
        bitmap.size = size
        appearance.performAsCurrentDrawingAppearance {
            host.cacheDisplay(in: host.bounds, to: bitmap)
        }
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw RenderError.bitmap }
        return data
    }
}

enum RenderError: Error, CustomStringConvertible {
    case bitmap

    var description: String { "Could not draw the view into a bitmap." }
}
