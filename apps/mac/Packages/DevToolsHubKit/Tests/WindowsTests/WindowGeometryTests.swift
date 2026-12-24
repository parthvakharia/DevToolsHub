import CoreGraphics
import Testing
@testable import Windows

@Suite struct WindowGeometryTests {
    private let area = CGRect(x: 0, y: 30, width: 1500, height: 900)
    private let window = CGRect(x: 100, y: 100, width: 600, height: 400)

    private func frame(_ action: WindowAction, step: Int = 0, gap: CGFloat = 0) -> CGRect? {
        WindowGeometry.frame(for: action, window: window, area: area, step: step, gap: gap)
    }

    @Test func fillsPartsOfTheScreen() {
        #expect(frame(.leftHalf) == CGRect(x: 0, y: 30, width: 750, height: 900))
        #expect(frame(.bottomRight) == CGRect(x: 750, y: 480, width: 750, height: 450))
        #expect(frame(.centerThird) == CGRect(x: 500, y: 30, width: 500, height: 900))
        #expect(frame(.maximize) == area)
    }

    @Test func pressingAgainChangesTheSize() {
        #expect(frame(.rightHalf, step: 1) == CGRect(x: 500, y: 30, width: 1000, height: 900))
        #expect(frame(.rightHalf, step: 2) == CGRect(x: 1000, y: 30, width: 500, height: 900))
        #expect(frame(.rightHalf, step: 3) == frame(.rightHalf))
        #expect(frame(.maximize, step: 1) == area)
    }

    @Test func gapsAreEvenBetweenWindowsAndEdges() throws {
        let left = try #require(frame(.leftHalf, gap: 10))
        let right = try #require(frame(.rightHalf, gap: 10))
        #expect(left.minX == 10)
        #expect(right.minX - left.maxX == 10)
        #expect(right.maxX == 1490)
        #expect(left.minY == 40)
        #expect(left.maxY == 920)
    }

    @Test func neighborsMeetOnOddWidths() throws {
        let odd = CGRect(x: 0, y: 0, width: 1511, height: 901)
        let frames = try [WindowAction.firstThird, .centerThird, .lastThird].map {
            try #require(WindowGeometry.frame(for: $0, window: window, area: odd))
        }
        #expect(frames[0].maxX == frames[1].minX)
        #expect(frames[1].maxX == frames[2].minX)
        #expect(frames[2].maxX == 1511)
    }

    @Test func centersAndStretches() {
        #expect(frame(.center) == CGRect(x: 450, y: 280, width: 600, height: 400))
        #expect(frame(.maximizeHeight) == CGRect(x: 100, y: 30, width: 600, height: 900))
    }

    @Test func resizingStaysOnScreen() throws {
        var current = window
        for _ in 0..<40 {
            current = try #require(WindowGeometry.frame(for: .larger, window: current, area: area))
            #expect(area.contains(current))
        }
        #expect(current == area)
        for _ in 0..<40 {
            current = try #require(WindowGeometry.frame(for: .smaller, window: current, area: area))
        }
        #expect(current.width >= area.width / 4 && current.height >= area.height / 4)
    }

    @Test func widthChangesAwayFromTheScreenEdge() throws {
        func change(_ action: WindowAction, _ start: WindowAction, gap: CGFloat = 0) throws -> (CGRect, CGRect) {
            let before = try #require(frame(start, gap: gap))
            let after = WindowGeometry.frame(for: action, window: before, area: area, gap: gap)
            return (before, try #require(after))
        }
        #expect(try change(.wider, .firstTwoThirds).1 == CGRect(x: 0, y: 30, width: 1060, height: 900))
        #expect(try change(.narrower, .firstTwoThirds).1 == CGRect(x: 0, y: 30, width: 940, height: 900))
        #expect(try change(.wider, .lastTwoThirds).1 == CGRect(x: 440, y: 30, width: 1060, height: 900))
        #expect(try change(.wider, .centerThird).1 == CGRect(x: 470, y: 30, width: 560, height: 900))
        #expect(try change(.wider, .maximize).1 == area)

        let (before, after) = try change(.wider, .rightHalf, gap: 10)
        #expect(after.maxX == before.maxX)
        #expect(after.width == before.width + 60)
        #expect(after.minY == before.minY && after.height == before.height)
    }

    @Test func windowsThatCannotShrinkStayAgainstTheirEdge() {
        let right = CGRect(x: 1000, y: 30, width: 500, height: 900)
        #expect(WindowGeometry.settle(CGSize(width: 800, height: 900), target: right, area: area) == CGPoint(x: 700, y: 30))
        let left = CGRect(x: 0, y: 30, width: 500, height: 900)
        #expect(WindowGeometry.settle(CGSize(width: 800, height: 900), target: left, area: area) == CGPoint(x: 0, y: 30))
        #expect(WindowGeometry.settle(CGSize(width: 2000, height: 1200), target: right, area: area) == area.origin)
    }

    @Test func movesBetweenDisplays() {
        let other = CGRect(x: 1500, y: 0, width: 3000, height: 1800)
        #expect(WindowGeometry.move(CGRect(x: 750, y: 30, width: 750, height: 900), from: area, to: other)
            == CGRect(x: 3000, y: 0, width: 1500, height: 1800))
        #expect(WindowGeometry.display(of: CGRect(x: 1400, y: 100, width: 600, height: 400), in: [area, other]) == 1)
        #expect(WindowGeometry.display(of: CGRect(x: -900, y: 100, width: 600, height: 400), in: [area, other]) == 0)
        #expect(WindowGeometry.display(of: window, in: []) == nil)
    }
}
