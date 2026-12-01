import SaturnUI
import SwiftUI

enum PaletteEntrance: Equatable {
    case instant
    case fade
    case flight(from: CGRect)

    var isFlight: Bool {
        if case .flight = self { return true }
        return false
    }

    var initialStage: PaletteStage {
        switch self {
        case .instant: .shown
        case .fade: .hidden
        case .flight: .launch
        }
    }
}

enum PaletteStage: Int, Comparable {
    case hidden
    case launch
    case lifted
    case centered
    case grown
    case shown

    static func < (lhs: PaletteStage, rhs: PaletteStage) -> Bool { lhs.rawValue < rhs.rawValue }

    var isFlying: Bool { self >= .launch && self <= .grown }

    var backdropOpacity: Double {
        switch self {
        case .hidden, .launch, .lifted: 0
        case .centered: 0.5
        case .grown, .shown: 1
        }
    }
}

struct PaletteFlightPath {
    let pill: CGRect
    let header: CGRect
    let layer: CGRect

    func frame(at stage: PaletteStage) -> CGRect {
        switch stage {
        case .hidden, .launch, .lifted:
            return pill
        case .centered:
            let center = CGPoint(x: layer.midX, y: header.midY)
            return CGRect(x: center.x - pill.width / 2, y: center.y - pill.height / 2, width: pill.width, height: pill.height)
        case .grown, .shown:
            return header
        }
    }
}

struct PaletteFlightCopy: View {
    let stage: PaletteStage
    let path: PaletteFlightPath
    let text: String
    let isPlaceholder: Bool

    var body: some View {
        let frame = path.frame(at: stage)
        let isGrown = stage >= .grown
        let isLifted = stage >= .lifted
        ZStack {
            pillLabel.opacity(isGrown ? 0 : 1)
            headerLabel.opacity(isGrown ? 1 : 0)
        }
        .frame(width: frame.width, height: frame.height)
        .background {
            let shape = RoundedRectangle(cornerRadius: isGrown ? 24 : 9, style: .continuous)
            ZStack {
                shape.fill(Tokens.side)
                shape.fill(Tokens.fill)
                shape.fill(Tokens.menu).opacity(isLifted ? 1 : 0)
            }
        }
        .scaleEffect(stage == .lifted ? 1.04 : 1)
        .shadow(color: .black.opacity(isLifted ? 0.45 : 0), radius: isLifted ? 24 : 0, y: isLifted ? 10 : 0)
        .position(x: frame.midX - path.layer.minX, y: frame.midY - path.layer.minY)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var pillLabel: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .semibold))
            Text("Search")
            Spacer(minLength: 0)
            Text("⌘K").font(Tokens.mono(11))
        }
        .font(.system(size: 13.5))
        .foregroundStyle(Tokens.text2)
        .padding(.horizontal, 10)
    }

    private var headerLabel: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass").font(.system(size: 16)).foregroundStyle(Theme.secondaryText)
            Text(text)
                .font(.system(size: 17))
                .foregroundStyle(isPlaceholder ? Theme.secondaryText : Tokens.text)
                .lineLimit(1)
            Spacer(minLength: 0)
            Text("esc")
                .font(.system(size: 11))
                .foregroundStyle(Theme.secondaryText)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Tokens.fill2, in: .rect(cornerRadius: 5))
        }
        .padding(.horizontal, 18)
    }
}
