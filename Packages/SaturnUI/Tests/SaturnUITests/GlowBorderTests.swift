import SwiftUI
import Testing

@testable import SaturnUI

@MainActor
struct GlowBorderTests {
    @Test func periodIsSixSeconds() {
        #expect(GlowBorder.period == 6)
    }

    @Test func palettesCloseTheLoop() {
        #expect(GlowBorder.darkPalette.count == 5)
        #expect(GlowBorder.lightPalette.count == 5)
        #expect(GlowBorder.darkPalette.first == GlowBorder.darkPalette.last)
        #expect(GlowBorder.lightPalette.first == GlowBorder.lightPalette.last)
        #expect(GlowBorder.darkPalette != GlowBorder.lightPalette)
    }

    @Test func lightGlowIsSofter() {
        #expect(GlowBorder.glowOpacity(isDark: false) < GlowBorder.glowOpacity(isDark: true))
        #expect(GlowBorder.glowOpacity(isDark: true) == 0.45)
    }

    @Test func paletteFollowsScheme() {
        #expect(GlowBorder.palette(isDark: true) == GlowBorder.darkPalette)
        #expect(GlowBorder.palette(isDark: false) == GlowBorder.lightPalette)
    }

    @Test func angleCompletesTurnEverySixSeconds() {
        #expect(GlowBorder.angle(at: 0, reduceMotion: false) == 0)
        #expect(GlowBorder.angle(at: 1.5, reduceMotion: false) == 90)
        #expect(GlowBorder.angle(at: 3, reduceMotion: false) == 180)
        #expect(GlowBorder.angle(at: 6, reduceMotion: false) == 0)
        #expect(GlowBorder.angle(at: 7.5, reduceMotion: false) == 90)
    }

    @Test func reduceMotionHoldsRingStill() {
        #expect(GlowBorder.angle(at: 2.2, reduceMotion: true) == 0)
        #expect(!GlowBorder.isAnimating(isActive: true, reduceMotion: true))
    }

    @Test func inactiveDoesNotAnimate() {
        #expect(!GlowBorder.isAnimating(isActive: false, reduceMotion: false))
        #expect(GlowBorder.isAnimating(isActive: true, reduceMotion: false))
    }

    @Test func modifierBuildsInBothStates() {
        _ = Color.clear.glowBorder(isActive: true, cornerRadius: 18)
        _ = Color.clear.glowBorder(isActive: false, cornerRadius: 18)
    }
}
