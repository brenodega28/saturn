import SwiftUI
import Testing
@testable import SaturnUI

struct SVGPathShapeTests {
    @Test func tokenizesCompactNumbers() {
        #expect(SVGPathTokenizer.tokens("m4.7 15-.2.079.5.5e-1Z") == [
            .command("m"), .number(4.7), .number(15), .number(-0.2), .number(0.079), .number(0.5), .number(0.05), .command("Z"),
        ])
    }

    @Test func parsesRelativeAndAbsoluteCommands() {
        let path = SVGPath.parse("M2 2h10v10H2z")
        #expect(path.boundingRect == CGRect(x: 2, y: 2, width: 10, height: 10))
    }

    @Test func treatsExtraMoveCoordinatesAsLines() {
        let path = SVGPath.parse("m1 1 4 0 0 4z")
        #expect(path.boundingRect == CGRect(x: 1, y: 1, width: 4, height: 4))
    }

    @Test func parsesCurves() {
        let path = SVGPath.parse("M0 0C0 10 10 10 10 0s10-10 10 0Q25 5 30 0t10 0")
        #expect(!path.isEmpty)
        #expect(path.boundingRect.maxX == 40)
    }

    @Test(arguments: [14.0, 15.0, 18.0, 64.0])
    func scaledStarburstFitsTarget(side: CGFloat) {
        let shape = SVGPathShape(
            "m4.7144 15.9555 4.7174-2.6471.079-.2307-.079-.1275h-.2307l-.7893-.0486L6.287.1335 6.6997 0l.9957.1336 12 23.8-.6679-.1214-12-3Z",
            viewBox: CGRect(x: 0, y: 0, width: 24, height: 24)
        )
        let target = CGRect(x: 3, y: 5, width: side, height: side)
        let bounds = shape.path(in: target).boundingRect

        #expect(!shape.path(in: target).isEmpty)
        #expect(bounds.width > 0 && bounds.height > 0)
        #expect(target.insetBy(dx: -0.001, dy: -0.001).contains(bounds))
    }

    @Test func centersInNonSquareRect() {
        let shape = SVGPathShape("M0 0h24v24H0z", viewBox: CGRect(x: 0, y: 0, width: 24, height: 24))
        let bounds = shape.path(in: CGRect(x: 0, y: 0, width: 40, height: 20)).boundingRect
        #expect(bounds == CGRect(x: 10, y: 0, width: 20, height: 20))
    }
}
