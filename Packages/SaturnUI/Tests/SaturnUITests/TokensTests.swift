import AppKit
import SwiftUI
import Testing
@testable import SaturnUI

@MainActor
struct TokensTests {
    func resolved(_ color: Color, _ name: NSAppearance.Name) -> (red: Int, green: Int, blue: Int, alpha: Double) {
        var result = (red: 0, green: 0, blue: 0, alpha: 0.0)
        NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
            let rgb = NSColor(color).usingColorSpace(.sRGB)!
            result = (Int((rgb.redComponent * 255).rounded()), Int((rgb.greenComponent * 255).rounded()), Int((rgb.blueComponent * 255).rounded()), Double(rgb.alphaComponent))
        }
        return result
    }

    typealias RGBA = (red: Int, green: Int, blue: Int, alpha: Double)

    func rgba(_ hex: UInt32, _ alpha: Double = 1) -> RGBA {
        (Int((hex >> 16) & 0xFF), Int((hex >> 8) & 0xFF), Int(hex & 0xFF), alpha)
    }

    func matches(_ color: Color, dark: RGBA, light: RGBA) -> Bool {
        func same(_ a: RGBA, _ b: RGBA) -> Bool {
            a.red == b.red && a.green == b.green && a.blue == b.blue && abs(a.alpha - b.alpha) < 0.002
        }
        return same(resolved(color, .darkAqua), dark) && same(resolved(color, .aqua), light)
    }

    @Test func tokensMatchTheEclipseBlueTable() {
        let table: [(String, Color, RGBA, RGBA)] = [
            ("desk", Tokens.desk, rgba(0x050506), rgba(0xE8E8ED)),
            ("window", Tokens.window, rgba(0x000000), rgba(0xFFFFFF)),
            ("side", Tokens.side, rgba(0x0A0A0C), rgba(0xF5F5F7)),
            ("raised", Tokens.raised, rgba(0x121216), rgba(0xFFFFFF)),
            ("card", Tokens.card, rgba(0x0E0E11), rgba(0xFFFFFF)),
            ("menu", Tokens.menu, rgba(0x1A1B20), rgba(0xFFFFFF)),
            ("bubble", Tokens.bubble, rgba(0x1B1C21), rgba(0xEFEFF2)),
            ("code", Tokens.code, rgba(0x0A0A0C), rgba(0xF5F5F7)),
            ("hair", Tokens.hair, rgba(0xFFFFFF, 0.08), rgba(0x000000, 0.08)),
            ("hair2", Tokens.hair2, rgba(0xFFFFFF, 0.12), rgba(0x000000, 0.14)),
            ("text", Tokens.text, rgba(0xF5F5F7), rgba(0x1D1D1F)),
            ("text2", Tokens.text2, rgba(0xEBEBF5, 0.62), rgba(0x3C3C43, 0.74)),
            ("text3", Tokens.text3, rgba(0xEBEBF5, 0.4), rgba(0x3C3C43, 0.5)),
            ("selection", Tokens.selection, rgba(0x8EC5FF, 0.12), rgba(0x000000, 0.06)),
            ("hover", Tokens.hover, rgba(0xFFFFFF, 0.05), rgba(0x000000, 0.035)),
            ("fill", Tokens.fill, rgba(0xFFFFFF, 0.06), rgba(0x000000, 0.05)),
            ("fill2", Tokens.fill2, rgba(0xFFFFFF, 0.12), rgba(0x000000, 0.1)),
            ("tabOn", Tokens.tabOn, rgba(0x8EC5FF, 0.16), rgba(0xFFFFFF)),
            ("primaryBackground", Tokens.primaryBackground, rgba(0xF5F5F7), rgba(0x1D1D1F)),
            ("primaryForeground", Tokens.primaryForeground, rgba(0x0A0A0C), rgba(0xFFFFFF)),
            ("link", Tokens.link, rgba(0x8EC5FF), rgba(0x0066CC)),
            ("accent", Tokens.accent, rgba(0x8EC5FF), rgba(0x0A84FF)),
            ("need", Tokens.need, rgba(0xE3F1FF), rgba(0x2F6FB0)),
            ("caution", Tokens.caution, rgba(0xFFB547), rgba(0x9A5200)),
            ("stuck", Tokens.stuck, rgba(0xFF5C8A), rgba(0xE80042)),
            ("spaceBlue", Tokens.spaceBlue, rgba(0x2E8BFF), rgba(0x0A5FE0)),
            ("build", Tokens.build, rgba(0xA99BFF), rgba(0x7059FF)),
            ("review", Tokens.review, rgba(0xC9A7FF), rgba(0x8F49FF)),
            ("done", Tokens.done, rgba(0x4FD1C5), rgba(0x228178)),
            ("idle", Tokens.idle, rgba(0x8C9BB8), rgba(0x60759C)),
            ("needBackground", Tokens.needBackground, rgba(0xE3F1FF, 0.1), rgba(0x2F6FB0, 0.08)),
            ("needLine", Tokens.needLine, rgba(0xE3F1FF, 0.4), rgba(0x2F6FB0, 0.35)),
            ("cautionBackground", Tokens.cautionBackground, rgba(0xFFB547, 0.09), rgba(0x9A5200, 0.07)),
            ("cautionLine", Tokens.cautionLine, rgba(0xFFB547, 0.4), rgba(0x9A5200, 0.38)),
            ("stuckBackground", Tokens.stuckBackground, rgba(0xFF5C8A, 0.09), rgba(0xE80042, 0.06)),
            ("stuckLine", Tokens.stuckLine, rgba(0xFF5C8A, 0.4), rgba(0xE80042, 0.35)),
            ("buildBackground", Tokens.buildBackground, rgba(0xA99BFF, 0.12), rgba(0x7059FF, 0.08)),
            ("reviewBackground", Tokens.reviewBackground, rgba(0xC9A7FF, 0.11), rgba(0x8F49FF, 0.1)),
            ("doneBackground", Tokens.doneBackground, rgba(0x4FD1C5, 0.12), rgba(0x228178, 0.08)),
            ("doneLine", Tokens.doneLine, rgba(0x4FD1C5, 0.35), rgba(0x228178, 0.3)),
            ("danger", Tokens.danger, rgba(0xFF5C8A), rgba(0xE80042)),
            ("live", Tokens.live, rgba(0x30D158), rgba(0x28A745)),
            ("scrim", Tokens.scrim, rgba(0x000000, 0.55), rgba(0x000000, 0.22)),
            ("shadow", Tokens.shadow, rgba(0x000000, 0.7), rgba(0x000000, 0.16)),
            ("accentLine", Tokens.accentLine, rgba(0x8EC5FF, 0.34), rgba(0x0A84FF, 0.3)),
            ("liveBadge", Tokens.liveBadge, rgba(0x000000, 0.6), rgba(0x000000, 0.6)),
            ("liveBadgeText", Tokens.liveBadgeText, rgba(0x4FD1C5, 1), rgba(0x4FD1C5, 1)),
            ("frameworkVite", Tokens.frameworkVite, rgba(0xA99BFF, 1), rgba(0xA99BFF, 1)),
            ("frameworkDjango", Tokens.frameworkDjango, rgba(0x26A866, 1), rgba(0x26A866, 1)),
            ("frameworkStorybook", Tokens.frameworkStorybook, rgba(0xFF7EB3, 1), rgba(0xFF7EB3, 1)),
        ]
        for (name, color, dark, light) in table {
            #expect(matches(color, dark: dark, light: light), "\(name)")
        }
    }

    @Test func themeAccentFollowsTheToken() {
        #expect(matches(Theme.accent, dark: rgba(0x8EC5FF), light: rgba(0x0A84FF)))
        #expect(matches(Theme.danger, dark: rgba(0xFF5C8A), light: rgba(0xE80042)))
        #expect(matches(Theme.neutral, dark: rgba(0x8C9BB8), light: rgba(0x60759C)))
    }

    @Test func buildingIsNotTheAccent() {
        #expect(!matches(Tokens.build, dark: rgba(0x8EC5FF), light: rgba(0x0A84FF)))
    }

    @Test func lightStatusColoursReadOnWhite() {
        func linear(_ value: Int) -> Double {
            let v = Double(value) / 255
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        for (name, color) in [("need", Tokens.need), ("stuck", Tokens.stuck), ("build", Tokens.build), ("review", Tokens.review), ("done", Tokens.done), ("idle", Tokens.idle), ("spaceBlue", Tokens.spaceBlue)] {
            let c = resolved(color, .aqua)
            let luminance = 0.2126 * linear(c.red) + 0.7152 * linear(c.green) + 0.0722 * linear(c.blue)
            #expect(1.05 / (luminance + 0.05) >= 4.5, "\(name)")
        }
    }

    @Test func cautionTitleReadsOnItsTintedCard() {
        func linear(_ value: Double) -> Double {
            let v = value / 255
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        func luminance(_ c: (Double, Double, Double)) -> Double {
            0.2126 * linear(c.0) + 0.7152 * linear(c.1) + 0.0722 * linear(c.2)
        }
        func over(_ top: RGBA, _ base: RGBA) -> (Double, Double, Double) {
            func mix(_ a: Int, _ b: Int) -> Double { Double(a) * top.alpha + Double(b) * (1 - top.alpha) }
            return (mix(top.red, base.red), mix(top.green, base.green), mix(top.blue, base.blue))
        }
        func opaque(_ c: RGBA) -> RGBA { (c.red, c.green, c.blue, 1) }
        func rounded(_ c: (Double, Double, Double)) -> RGBA { (Int(c.0.rounded()), Int(c.1.rounded()), Int(c.2.rounded()), 1) }
        for name in [NSAppearance.Name.darkAqua, .aqua] {
            let specCard = rounded(over(resolved(Tokens.hover, name), opaque(resolved(Tokens.window, name))))
            for base in [opaque(resolved(Tokens.card, name)), specCard] {
                let title = resolved(Tokens.caution, name)
                let tinted = luminance(over(resolved(Tokens.cautionBackground, name), base))
                let text = luminance((Double(title.red), Double(title.green), Double(title.blue)))
                let ratio = (max(text, tinted) + 0.05) / (min(text, tinted) + 0.05)
                #expect(ratio >= 4.5, "\(name.rawValue)")
            }
        }
    }

    @Test func cautionIsNotNeedsYou() {
        #expect(!matches(Tokens.caution, dark: rgba(0xE3F1FF), light: rgba(0x2F6FB0)))
        #expect(matches(Theme.warning, dark: rgba(0xE3F1FF), light: rgba(0x2F6FB0)))
    }

    @Test func monoIsSFMono() {
        #expect(Tokens.mono(12) == .system(size: 12, weight: .regular, design: .monospaced))
        #expect(Tokens.mono(13, weight: .semibold) == .system(size: 13, weight: .semibold, design: .monospaced))
    }

    @Test func appearanceMapsToAColorScheme() {
        #expect(Appearance.dark.colorScheme == .dark)
        #expect(Appearance.light.colorScheme == .light)
        #expect(Appearance.system.colorScheme == nil)
        #expect(Appearance(rawValue: "light") == .light)
    }
}

struct RobotFaceTests {
    @Test func roleIconsPickTheirFace() {
        #expect(RobotFace.Kind(icon: "commander") == .commander)
        #expect(RobotFace.Kind(icon: "lead") == .commander)
        #expect(RolePalette(id: "lead") == .commander)
        #expect(RobotFace.Kind(icon: "django") == .backend)
        #expect(RobotFace.Kind(icon: "react") == .frontend)
        #expect(RobotFace.Kind(icon: "qa") == .review)
        #expect(RobotFace.Kind(icon: "terminal") == .cli)
        #expect(RobotFace.Kind(icon: "sparkle") == .cli)
    }
}

@MainActor
struct SaturnMarkTests {
    @Test func drawsTheEclipseOnItsTile() throws {
        let renderer = ImageRenderer(content: SaturnMark().frame(width: 200, height: 200))
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        let bitmap = NSBitmapImageRep(cgImage: image)
        func pixel(_ x: Int, _ y: Int) -> NSColor { bitmap.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)! }

        #expect(pixel(0, 0).alphaComponent < 0.01)
        #expect(pixel(100, 100).brightnessComponent < 0.05)
        #expect(pixel(107, 121).brightnessComponent > 0.8)
        #expect(pixel(100, 190).alphaComponent > 0.99)
    }

    @Test func tintedMarkHasNoBlueRim() throws {
        let renderer = ImageRenderer(content: SaturnMark(style: .orbiting, tint: Color(hex: 0x3DDC97), animated: false).frame(width: 200, height: 200).environment(\.colorScheme, .dark))
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        let bitmap = NSBitmapImageRep(cgImage: image)
        var green = 0
        var blue = 0
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                let color = bitmap.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
                guard color.alphaComponent > 0.5 else { continue }
                if color.greenComponent > color.blueComponent + 0.15 { green += 1 }
                if color.blueComponent > color.greenComponent + 0.15 { blue += 1 }
            }
        }
        #expect(green > 0)
        #expect(blue == 0)
    }

    @Test(arguments: [ColorScheme.dark, .light]) func spaceBlueMarkIsStronglyBlue(scheme: ColorScheme) throws {
        let renderer = ImageRenderer(content: SaturnMark(style: .orbiting, tint: Tokens.spaceBlue, animated: false).frame(width: 200, height: 200).environment(\.colorScheme, scheme))
        renderer.scale = 1
        let image = try #require(renderer.cgImage)
        let bitmap = NSBitmapImageRep(cgImage: image)
        var green = 0
        var blue = 0
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                let color = bitmap.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
                guard color.alphaComponent > 0.5 else { continue }
                if color.greenComponent > color.blueComponent + 0.02 { green += 1 }
                if color.blueComponent > color.greenComponent + 0.25 { blue += 1 }
            }
        }
        #expect(blue > 0)
        #expect(green == 0)
    }
}
