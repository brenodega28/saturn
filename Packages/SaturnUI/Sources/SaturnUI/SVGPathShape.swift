import SwiftUI

public struct SVGPathShape: Shape {
    let source: Path
    let viewBox: CGRect

    public init(_ data: String, viewBox: CGRect) {
        self.source = SVGPath.parse(data)
        self.viewBox = viewBox
    }

    public func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / viewBox.width, rect.height / viewBox.height)
        let offsetX = rect.midX - viewBox.midX * scale
        let offsetY = rect.midY - viewBox.midY * scale
        return source.applying(CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: offsetX, ty: offsetY))
    }
}

public enum SVGPath {
    public static func parse(_ data: String) -> Path {
        var builder = SVGPathBuilder(tokens: SVGPathTokenizer.tokens(data))
        return builder.build()
    }
}

enum SVGPathToken: Equatable {
    case command(Character)
    case number(CGFloat)
}

enum SVGPathTokenizer {
    static func tokens(_ data: String) -> [SVGPathToken] {
        var tokens: [SVGPathToken] = []
        var number = ""
        var hasDot = false
        var hasExponent = false

        func flush() {
            if let value = Double(number) { tokens.append(.number(CGFloat(value))) }
            number = ""
            hasDot = false
            hasExponent = false
        }

        for char in data {
            switch char {
            case "0"..."9":
                number.append(char)
            case ".":
                if hasDot || hasExponent { flush() }
                hasDot = true
                number.append(char)
            case "-", "+":
                if let last = number.last, last == "e" || last == "E" {
                    number.append(char)
                } else {
                    flush()
                    number.append(char)
                }
            case "e", "E":
                hasExponent = true
                number.append(char)
            case _ where char.isLetter:
                flush()
                tokens.append(.command(char))
            default:
                flush()
            }
        }
        flush()
        return tokens
    }
}

struct SVGPathBuilder {
    let tokens: [SVGPathToken]
    var index = 0
    var path = Path()
    var current = CGPoint.zero
    var subpathStart = CGPoint.zero
    var lastCubicControl: CGPoint?
    var lastQuadControl: CGPoint?

    init(tokens: [SVGPathToken]) {
        self.tokens = tokens
    }

    mutating func build() -> Path {
        var command: Character?
        while index < tokens.count {
            if case .command(let next) = tokens[index] {
                command = next
                index += 1
                if next == "Z" || next == "z" {
                    closeSubpath()
                    continue
                }
            }
            guard let active = command, hasNumber else {
                index += 1
                continue
            }
            apply(active)
            if active == "M" { command = "L" }
            if active == "m" { command = "l" }
        }
        return path
    }

    private var hasNumber: Bool {
        guard index < tokens.count, case .number = tokens[index] else { return false }
        return true
    }

    private mutating func number() -> CGFloat {
        guard index < tokens.count, case .number(let value) = tokens[index] else { return 0 }
        index += 1
        return value
    }

    private mutating func point(relative: Bool) -> CGPoint {
        let x = number()
        let y = number()
        return relative ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
    }

    private mutating func apply(_ command: Character) {
        let relative = command.isLowercase
        var cubicControl: CGPoint?
        var quadControl: CGPoint?

        switch command.uppercased() {
        case "M":
            current = point(relative: relative)
            subpathStart = current
            path.move(to: current)
        case "L":
            current = point(relative: relative)
            path.addLine(to: current)
        case "H":
            let x = number()
            current.x = relative ? current.x + x : x
            path.addLine(to: current)
        case "V":
            let y = number()
            current.y = relative ? current.y + y : y
            path.addLine(to: current)
        case "C":
            let control1 = point(relative: relative)
            let control2 = point(relative: relative)
            let end = point(relative: relative)
            path.addCurve(to: end, control1: control1, control2: control2)
            cubicControl = control2
            current = end
        case "S":
            let control1 = reflected(lastCubicControl)
            let control2 = point(relative: relative)
            let end = point(relative: relative)
            path.addCurve(to: end, control1: control1, control2: control2)
            cubicControl = control2
            current = end
        case "Q":
            let control = point(relative: relative)
            let end = point(relative: relative)
            path.addQuadCurve(to: end, control: control)
            quadControl = control
            current = end
        case "T":
            let control = reflected(lastQuadControl)
            let end = point(relative: relative)
            path.addQuadCurve(to: end, control: control)
            quadControl = control
            current = end
        default:
            index += 1
        }

        lastCubicControl = cubicControl
        lastQuadControl = quadControl
    }

    private func reflected(_ control: CGPoint?) -> CGPoint {
        guard let control else { return current }
        return CGPoint(x: 2 * current.x - control.x, y: 2 * current.y - control.y)
    }

    private mutating func closeSubpath() {
        path.closeSubpath()
        current = subpathStart
        lastCubicControl = nil
        lastQuadControl = nil
    }
}
