import CoreGraphics
import Foundation
import Testing
@testable import Spaces

/// Returns whatever layout the test sets, like macOS would.
@MainActor
final class FakeReader: SpaceReading {
    var raw: [[String: Any]]? = []
    /// The active ManagedSpaceID. Nil means macOS didn't say.
    var active: Int?
    func read() -> [DisplaySpaces]? { raw.map { SpaceLayout.parse($0) } }
    func activeSpaceID() -> Int? { active }
}

private func space(_ uuid: String, _ id: Int, type: Int = 0) -> [String: Any] {
    ["uuid": uuid, "ManagedSpaceID": id, "type": type, "id64": id]
}

private func display(_ id: String, _ spaces: [[String: Any]], current: String) -> [String: Any] {
    let currentSpace = spaces.first { ($0["uuid"] as? String) == current } ?? [:]
    return ["Display Identifier": id, "Spaces": spaces, "Current Space": currentSpace]
}

@MainActor
private func makeNames(_ reader: FakeReader) -> (SpaceNames, UserDefaults) {
    let defaults = UserDefaults(suiteName: "spaces-test-\(UUID().uuidString)")!
    return (SpaceNames(reader: reader, defaults: defaults), defaults)
}

@Suite struct SpaceLayoutTests {
    @Test func readsDisplaysSpacesAndNumbers() {
        let layout = SpaceLayout.parse([
            display("D1", [space("A", 3), space("F", 9, type: 4), space("B", 4)], current: "B"),
            display("D2", [space("C", 5)], current: "C"),
        ])
        #expect(layout.map(\.displayID) == ["D1", "D2"])
        #expect(layout[0].spaces.map(\.number) == [1, nil, 2])
        #expect(layout[0].spaces[1].isFullScreen)
        #expect(layout[0].current?.uuid == "B")
        #expect(layout[1].current?.number == 3)
    }

    @Test func countsFromTheMainDisplay() {
        let raw = [display("Left", [space("A", 1), space("B", 2)], current: "A"), display("Main", [space("C", 3)], current: "C")]
        let layout = SpaceLayout.parse(raw, mainDisplay: "Main")
        #expect(layout.map(\.displayID) == ["Main", "Left"])
        #expect(layout.flatMap(\.spaces).map(\.number) == [1, 2, 3])
    }

    @Test func skipsWhatItDoesNotUnderstand() {
        let layout = SpaceLayout.parse([
            ["Spaces": [space("A", 1)]], // No display ID.
            display("D1", [["uuid": "X"], space("A", 3), ["ManagedSpaceID": "nope"]], current: "A"),
        ])
        #expect(layout.count == 1)
        #expect(layout[0].spaces.map(\.uuid) == ["A"])
    }

    @Test func emptyUUIDUsesTheID() {
        let layout = SpaceLayout.parse([
            ["Display Identifier": "Main", "Spaces": [space("", 1), space("B", 2)],
             "Current Space": ["uuid": "", "ManagedSpaceID": 1]],
        ])
        #expect(layout[0].spaces[0].uuid == "id-1")
        #expect(layout[0].currentUUID == "id-1")
    }

    @MainActor @Test func readsThisMac() {
        // macOS gives a list without any permission. If a future version stops, this is nil, not a crash.
        if let displays = SystemSpaceReader().read() {
            #expect(!displays.isEmpty)
            #expect(displays.allSatisfy { $0.current != nil })
        }
    }
}

@Suite struct SpaceNamesTests {
    @MainActor @Test func defaultNamesAndRenaming() {
        let reader = FakeReader()
        reader.raw = [display("D1", [space("A", 3), space("B", 4), space("F", 9, type: 4)], current: "A")]
        let (names, defaults) = makeNames(reader)
        let spaces = names.displays[0].spaces
        #expect(names.name(for: spaces[0]) == "Desktop 1")
        #expect(names.name(for: spaces[1]) == "Desktop 2")
        #expect(names.name(for: spaces[2]) == "Full-Screen App")
        names.rename(spaces[1], to: "  Work  ")
        #expect(names.name(for: spaces[1]) == "Work")
        #expect(names.customName(for: spaces[1]) == "Work")
        names.rename(spaces[1], to: "   ")
        #expect(names.name(for: spaces[1]) == "Desktop 2")
        names.rename(spaces[0], to: String(repeating: "x", count: 200))
        #expect(names.name(for: spaces[0]).count == 60)
        // Saved, so a new instance reads it back.
        let again = SpaceNames(reader: reader, defaults: defaults)
        #expect(again.name(for: spaces[0]).count == 60)
    }

    @MainActor @Test func announcesArrivalOnlyWhenTheSpaceChanges() {
        let reader = FakeReader()
        reader.raw = [display("D1", [space("A", 3), space("B", 4)], current: "A")]
        let (names, _) = makeNames(reader)
        var arrivals: [String] = []
        names.onArrive = { arrivals.append($0.uuid) }
        names.refresh()
        #expect(arrivals.isEmpty)
        reader.raw = [display("D1", [space("A", 3), space("B", 4)], current: "B")]
        names.refresh()
        #expect(arrivals == ["B"])
        #expect(names.current?.uuid == "B")
        names.refresh(announces: false)
        #expect(arrivals == ["B"])
    }

    @MainActor @Test func nameFollowsASpaceDraggedToAnotherDisplay() {
        let reader = FakeReader()
        reader.raw = [
            display("D1", [space("A", 3), space("B", 4)], current: "A"),
            display("D2", [space("C", 5)], current: "C"),
        ]
        let (names, _) = makeNames(reader)
        names.rename(names.displays[0].spaces[1], to: "Design")
        // B is dragged to the second display, where it is now the second desktop.
        reader.raw = [
            display("D1", [space("A", 3)], current: "A"),
            display("D2", [space("C", 5), space("B", 4)], current: "C"),
        ]
        names.refresh()
        let moved = names.displays[1].spaces[1]
        #expect(moved.displayID == "D2")
        #expect(moved.number == 3)
        #expect(names.name(for: moved) == "Design")
    }

    @MainActor @Test func namesSurviveADisplayBeingUnplugged() {
        let reader = FakeReader()
        reader.raw = [
            display("D1", [space("A", 3)], current: "A"),
            display("D2", [space("C", 5)], current: "C"),
        ]
        let (names, _) = makeNames(reader)
        names.rename(names.displays[1].spaces[0], to: "Chat")
        var arrivals = 0
        names.onArrive = { _ in arrivals += 1 }
        // macOS moves the unplugged display's Spaces to the one left.
        reader.raw = [display("D1", [space("A", 3), space("C", 5)], current: "A")]
        names.refresh()
        #expect(arrivals == 0)
        #expect(names.name(for: names.displays[0].spaces[1]) == "Chat")
        // Plugged back in: not an arrival either, and the name is still there.
        reader.raw = [
            display("D1", [space("A", 3)], current: "A"),
            display("D2", [space("C", 5)], current: "C"),
        ]
        names.refresh()
        #expect(arrivals == 0)
        #expect(names.name(for: names.displays[1].spaces[0]) == "Chat")
    }

    @MainActor @Test func arrivalOnTheSecondDisplay() {
        let reader = FakeReader()
        reader.raw = [
            display("D1", [space("A", 3)], current: "A"),
            display("D2", [space("C", 5), space("E", 6)], current: "C"),
        ]
        let (names, _) = makeNames(reader)
        var arrived: SpaceInfo?
        names.onArrive = { arrived = $0 }
        reader.raw = [
            display("D1", [space("A", 3)], current: "A"),
            display("D2", [space("C", 5), space("E", 6)], current: "E"),
        ]
        reader.active = 6
        names.refresh()
        #expect(arrived?.uuid == "E")
        #expect(arrived?.displayID == "D2")
        #expect(names.current?.uuid == "E")
    }

    @MainActor @Test func fullScreenSpacesUseTheAppName() {
        let reader = FakeReader()
        reader.raw = [display("D1", [space("A", 3), space("F", 9, type: 4)], current: "A")]
        let (names, _) = makeNames(reader)
        reader.raw = [display("D1", [space("A", 3), space("F", 9, type: 4)], current: "F")]
        names.refresh()
        #expect(names.name(for: names.displays[0].spaces[1]) == "Full-Screen App")
        names.noteApp("Xcode", for: names.displays[0].spaces[1])
        names.noteApp("Safari", for: names.displays[0].spaces[0]) // Not full screen: ignored.
        #expect(names.name(for: names.displays[0].spaces[1]) == "Xcode")
        #expect(names.name(for: names.displays[0].spaces[0]) == "Desktop 1")
        names.rename(names.displays[0].spaces[1], to: "Build")
        #expect(names.name(for: names.displays[0].spaces[1]) == "Build")
    }

    @MainActor @Test func currentIsTheActiveSpaceOnAnyDisplay() {
        let reader = FakeReader()
        reader.raw = [
            display("D1", [space("A", 3)], current: "A"),
            display("D2", [space("C", 5)], current: "C"),
        ]
        reader.active = 5
        let (names, _) = makeNames(reader)
        // You're using the second display, though nothing switched since launch.
        #expect(names.current?.uuid == "C")
        reader.active = 3
        names.refresh(announces: false)
        #expect(names.current?.uuid == "A")
    }

    @MainActor @Test func aQuietRefreshDoesNotSwallowTheArrival() {
        let reader = FakeReader()
        reader.raw = [display("D1", [space("A", 3), space("B", 4)], current: "A")]
        let (names, _) = makeNames(reader)
        var arrivals: [String] = []
        names.onArrive = { arrivals.append($0.uuid) }
        reader.raw = [display("D1", [space("A", 3), space("B", 4)], current: "B")]
        // Such as opening the menu just as you switch, before macOS's notice arrives.
        names.refresh(announces: false)
        names.refresh()
        #expect(arrivals == ["B"])
        // Only once.
        names.refresh()
        #expect(arrivals == ["B"])
    }

    @MainActor @Test func connectingADisplayIsNotAnArrival() {
        let reader = FakeReader()
        reader.raw = [display("D1", [space("A", 3)], current: "A")]
        reader.active = 3
        let (names, _) = makeNames(reader)
        var arrivals = 0
        names.onArrive = { _ in arrivals += 1 }
        reader.raw = [display("D1", [space("A", 3)], current: "A"), display("D2", [space("C", 5)], current: "C")]
        names.refresh()
        #expect(arrivals == 0)
    }

    @MainActor @Test func reportsChangesSuchAsReordering() {
        let reader = FakeReader()
        reader.raw = [display("D1", [space("A", 3), space("B", 4)], current: "A")]
        let (names, _) = makeNames(reader)
        var changes = 0
        names.onChange = { changes += 1 }
        names.refresh(announces: false)
        #expect(changes == 0)
        // B dragged in front of A: A is now Desktop 2, so the menu bar must update.
        reader.raw = [display("D1", [space("B", 4), space("A", 3)], current: "A")]
        names.refresh(announces: false)
        #expect(changes == 1)
        #expect(names.name(for: names.current!) == "Desktop 2")
        reader.raw = nil
        names.refresh()
        #expect(changes == 2)
    }

    @MainActor @Test func unavailableWhenMacOSGivesNothing() {
        let reader = FakeReader()
        reader.raw = nil
        let (names, _) = makeNames(reader)
        #expect(!names.isAvailable)
        #expect(names.current == nil)
        reader.raw = [display("D1", [space("A", 3)], current: "A")]
        names.refresh()
        #expect(names.isAvailable)
    }

    @MainActor @Test func settingsAreSavedAndClamped() {
        let reader = FakeReader()
        let (names, defaults) = makeNames(reader)
        #expect(names.showsOverlay)
        #expect(names.position == .center)
        #expect(names.duration == 1.5)
        names.position = .bottomRight
        names.duration = 99
        names.size = .large
        names.showsInMenuBar = true
        #expect(names.duration == SpaceNames.durationRange.upperBound)
        let again = SpaceNames(reader: reader, defaults: defaults)
        #expect(again.position == .bottomRight)
        #expect(again.duration == SpaceNames.durationRange.upperBound)
        #expect(again.size == .large)
        #expect(again.showsInMenuBar)
    }

    @MainActor @Test func forgetsOnlyMissingSpaces() {
        let reader = FakeReader()
        reader.raw = [display("D1", [space("A", 3), space("B", 4)], current: "A")]
        let (names, _) = makeNames(reader)
        names.rename(names.displays[0].spaces[0], to: "One")
        names.rename(names.displays[0].spaces[1], to: "Two")
        reader.raw = [display("D1", [space("A", 3)], current: "A")]
        names.refresh()
        names.forgetMissing()
        #expect(names.names == ["A": "One"])
    }
}

@Suite struct OverlayPositionTests {
    let frame = CGRect(x: 100, y: 50, width: 1000, height: 800)
    let size = CGSize(width: 200, height: 60)

    @Test func placesEachCorner() {
        #expect(OverlayPosition.topLeft.origin(for: size, in: frame) == CGPoint(x: 124, y: 766))
        #expect(OverlayPosition.topCenter.origin(for: size, in: frame) == CGPoint(x: 500, y: 766))
        #expect(OverlayPosition.topRight.origin(for: size, in: frame) == CGPoint(x: 876, y: 766))
        #expect(OverlayPosition.center.origin(for: size, in: frame) == CGPoint(x: 500, y: 420))
        #expect(OverlayPosition.bottomLeft.origin(for: size, in: frame) == CGPoint(x: 124, y: 74))
        #expect(OverlayPosition.bottomCenter.origin(for: size, in: frame) == CGPoint(x: 500, y: 74))
        #expect(OverlayPosition.bottomRight.origin(for: size, in: frame) == CGPoint(x: 876, y: 74))
    }

    @Test func staysOnScreenWhenTooBig() {
        let huge = CGSize(width: 2000, height: 900)
        for position in OverlayPosition.allCases {
            let origin = position.origin(for: huge, in: frame)
            #expect(origin.x == frame.minX, "\(position)")
            #expect(origin.y == frame.minY, "\(position)")
        }
    }
}

/// Positions as macOS 26 reported them on a 1792 by 1120 screen.
@Suite struct MissionControlBarTests {
    private let screen = CGRect(x: 0, y: 0, width: 1792, height: 1120)

    @Test func coversTheLabelsInTheSmallBar() throws {
        let bar = MissionControlBar(displayFrame: screen, frame: CGRect(x: 0, y: 0, width: 1792, height: 40), spaces: [
            CGRect(x: 814, y: -32, width: 65, height: 24), CGRect(x: 911, y: -32, width: 67, height: 24),
        ])
        let first = try #require(bar.spot(at: 0, isFullScreen: false)), second = try #require(bar.spot(at: 1, isFullScreen: false))
        #expect(first.center == CGPoint(x: 846.5, y: 20))
        #expect(first.minWidth >= 65)
        #expect(first.center.x + first.maxWidth / 2 < second.center.x - second.maxWidth / 2)
    }

    @Test func goesUnderThePicturesInTheLargeBar() throws {
        let bar = MissionControlBar(displayFrame: screen, frame: CGRect(x: 0, y: 0, width: 1792, height: 146), spaces: [
            CGRect(x: 824, y: 28, width: 144, height: 90), CGRect(x: 1000, y: 28, width: 144, height: 90),
        ])
        let spot = try #require(bar.spot(at: 1, isFullScreen: false))
        #expect(spot.center == CGPoint(x: 1072, y: 132))
        #expect(spot.center.y - spot.height / 2 > 118)
        #expect(spot.center.y + spot.height / 2 < 146)
        #expect(bar.spot(at: 1, isFullScreen: true)?.minWidth == 144)
    }

    @Test func leavesOutASpaceDraggedAway() {
        let bar = MissionControlBar(displayFrame: screen, frame: CGRect(x: 0, y: 0, width: 1792, height: 146),
                                    spaces: [CGRect(x: 824, y: 400, width: 144, height: 90)])
        #expect(bar.spot(at: 0, isFullScreen: false) == nil)
    }

    @MainActor @Test func namesInMissionControlStartOff() {
        let (names, defaults) = makeNames(FakeReader())
        #expect(!names.showsInMissionControl)
        var calls = 0
        names.onMissionControlChange = { calls += 1 }
        names.showsInMissionControl = true
        #expect(calls == 1)
        #expect(SpaceNames(reader: FakeReader(), defaults: defaults).showsInMissionControl)
    }
}

@Suite struct SpaceColorTests {
    @MainActor @Test func colorsAreSavedAndCleared() throws {
        let reader = FakeReader()
        reader.raw = [display("Main", [space("A", 1), space("B", 2)], current: "A")]
        let (names, defaults) = makeNames(reader)
        let (a, b) = (names.displays[0].spaces[0], names.displays[0].spaces[1])
        #expect(names.color(for: a) == nil)
        names.setColor(.teal, for: a)
        names.setColor(.red, for: b)
        names.setColor(nil, for: b)
        let reopened = SpaceNames(reader: reader, defaults: defaults)
        #expect(reopened.color(for: a) == .teal)
        #expect(reopened.color(for: b) == nil)
        reader.raw = [display("Main", [space("B", 2)], current: "B")]
        reopened.refresh()
        reopened.forgetMissing()
        #expect(reopened.colors.isEmpty)
    }
}

@Suite struct MissionControlSessionTests {
    private let start = Date(timeIntervalSince1970: 0)
    private let bars = [MissionControlBar(displayFrame: .zero, frame: .zero, spaces: [])]

    private func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }

    @Test func comesBackWhenItDidNotReallyClose() {
        var session = MissionControlSession(at: start)
        #expect(session.next(.open(bars), at: at(0.1)) == .show(bars))
        session.saidClosed(at: at(1))
        #expect(session.next(.open(bars), at: at(1.1)) == .wait)
        #expect(session.next(.open(bars), at: at(1.7)) == .show(bars))
    }

    @Test func finishesOnceItIsGone() {
        var session = MissionControlSession(at: start)
        _ = session.next(.open(bars), at: at(1))
        session.saidClosed(at: at(1))
        #expect(session.next(.closed, at: at(1.5)) == .wait)
        #expect(session.next(.closed, at: at(2.1)) == .finish)
    }

    @Test func reopeningShowsNamesAtOnce() {
        var session = MissionControlSession(at: start)
        session.saidClosed(at: at(1))
        session.reopened()
        #expect(session.next(.open(bars), at: at(1.1)) == .show(bars))
    }

    @Test func waitsForABusyDock() {
        var session = MissionControlSession(at: start)
        _ = session.next(.open(bars), at: at(1))
        #expect(session.next(.unknown, at: at(4)) == .wait)
        #expect(session.next(.open(bars), at: at(4.1)) == .show(bars))
        #expect(session.next(.unknown, at: at(9.5)) == .finish)
    }

    @Test func looksAgainWithoutAChange() {
        var session = MissionControlSession(at: start)
        #expect(session.next(.open(bars), at: at(0)) == .show(bars))
        #expect(session.next(.open(bars), at: at(0.05)) == .wait)
        #expect(session.next(.open(bars), at: at(0.3)) == .show(bars))
    }
}

/// Positions as macOS 27 reported them on two 1920 by 1080 screens, checked against pictures of the bar.
@Suite struct WindowManagerBarTests {
    private let screen = CGRect(x: -1920, y: 0, width: 1920, height: 1080)

    private func bar(height: CGFloat, y: CGFloat, _ x: [CGFloat]) -> MissionControlBar {
        MissionControlBar(displayFrame: screen, frame: CGRect(x: -1920, y: 0, width: 1920, height: height),
                          windowManagerSpaces: x.map { CGRect(x: $0, y: y, width: 190, height: 129) })
    }

    @Test func coversTheLabelsInTheSmallBar() throws {
        let bar = bar(height: 40, y: -32.5, [-1005.5, -916])
        let first = try #require(bar.spot(at: 0, isFullScreen: false)), second = try #require(bar.spot(at: 1, isFullScreen: false))
        #expect(first.center == CGPoint(x: -1005.5, y: 20))
        #expect(second.center == CGPoint(x: -916, y: 20))
        // macOS's highlight around the current label is 88 wide.
        #expect(first.minWidth >= 86)
        #expect(first.center.x + first.maxWidth / 2 < second.center.x - second.maxWidth / 2)
    }

    @Test func goesUnderThePicturesInTheLargeBar() throws {
        let bar = bar(height: 146, y: 77.5, [-1056, -864])
        #expect(bar.spaces[0] == CGRect(x: -1136, y: 28, width: 160, height: 90))
        #expect(try #require(bar.spot(at: 1, isFullScreen: false)).center == CGPoint(x: -864, y: 132))
    }

    @Test func hidesNamesWhileTheBarGrows() {
        let start = Date(timeIntervalSince1970: 0)
        let small = [bar(height: 40, y: -32.5, [-916])], large = [bar(height: 146, y: 77.5, [-960])]
        var session = MissionControlSession(at: start, settles: 0.5)
        #expect(session.next(.open(small), at: start) == .show(small))
        #expect(session.next(.open(large), at: start.addingTimeInterval(0.1)) == .show([]))
        #expect(session.next(.open(large), at: start.addingTimeInterval(0.3)) == .wait)
        #expect(session.next(.open(large), at: start.addingTimeInterval(0.7)) == .show(large))
        #expect(session.next(.closed, at: start.addingTimeInterval(0.8)) == .show([]))
        #expect(session.next(.open(small), at: start.addingTimeInterval(0.9)) == .show(small))
    }
}
