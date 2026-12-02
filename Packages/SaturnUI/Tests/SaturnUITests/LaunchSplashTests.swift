import AppKit
import SwiftUI
import Testing
@testable import SaturnUI

@MainActor
struct LaunchSplashTests {
    func render(_ view: some View) throws -> NSBitmapImageRep {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        return NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
    }

    func pixel(_ bitmap: NSBitmapImageRep, _ x: Int, _ y: Int) -> NSColor {
        bitmap.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
    }

    @Test func rendersTheSplashOnBlack() throws {
        let bitmap = try render(LaunchSplash(status: "Checking your setup…", version: "6.0").frame(width: 960, height: 620))
        #expect(bitmap.pixelsWide == 960 && bitmap.pixelsHigh == 620)
        let corner = pixel(bitmap, 959, 619)
        #expect(corner.alphaComponent > 0.99)
        #expect(corner.brightnessComponent < 0.2)
        let brightest = (0..<620).map { pixel(bitmap, 480, $0).brightnessComponent }.max() ?? 0
        #expect(brightest > 0.8)
    }

    @Test func orbitingMarkHasNoTile() throws {
        let bitmap = try render(SaturnMark(style: .orbiting).frame(width: 200, height: 200))
        #expect(pixel(bitmap, 100, 100).brightnessComponent < 0.05)
        #expect(pixel(bitmap, 107, 121).brightnessComponent > 0.8)
        #expect(pixel(bitmap, 6, 100).alphaComponent < 0.3)
    }

    @Test func reduceMotionParksTheGlintAtDashOffsetSixty() {
        #expect(OrbitMotion.still.glintStart == 0.4)
        #expect(OrbitMotion.still.haloScale == 1)
        #expect(ShimmerTrack.barOffset(nil) == 0)
    }

    @Test func motionFollowsTheArtboardKeyframes() {
        let start = OrbitMotion(time: 0)
        #expect(abs(start.haloOpacity - 0.6) < 0.001 && abs(start.haloScale - 0.98) < 0.001 && abs(start.rimOpacity - 0.35) < 0.001)
        let peak = OrbitMotion(time: 1.2)
        #expect(abs(peak.haloOpacity - 1) < 0.001 && abs(peak.haloScale - 1.02) < 0.001 && abs(peak.rimOpacity - 0.55) < 0.001)
        #expect(abs(OrbitMotion(time: 0.6).glintStart - 0.25) < 0.001)
        #expect(ShimmerTrack.barOffset(0) == -72)
        #expect(abs(ShimmerTrack.barOffset(1) - 187.2) < 0.001)
        #expect(abs(ShimmerTrack.sweep(0.5) - 0.5) > 0.01)
    }

    @Test func versionLabelHidesWhenMissing() {
        #expect(LaunchSplash.versionLabel("6.0") == "v6.0")
        #expect(LaunchSplash.versionLabel(nil) == nil)
        #expect(LaunchSplash.versionLabel("") == nil)
    }
}
