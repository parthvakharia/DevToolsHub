import CoreGraphics
import Testing
@testable import Windows

@Suite struct WindowOrderTests {
    private func sort(
        _ onScreen: [CGWindowID], elsewhere: [CGWindowID] = [], tucked: [CGWindowID] = [],
        history: [CGWindowID] = [], current: CGWindowID? = nil
    ) -> [CGWindowID] {
        WindowOrder.sort(
            onScreen: onScreen, elsewhere: elsewhere, tucked: tucked, history: history, current: current)
    }

    @Test func visibleWindowsKeepTheirOrder() {
        #expect(sort([3, 1, 2], history: [1, 2, 3], current: 3) == [3, 1, 2])
    }

    @Test func goesBackToAWindowOnAnotherDesktop() {
        // 9 is full screen on another desktop and was in use just before 1.
        #expect(sort([1, 2], elsewhere: [8, 9], history: [1, 9, 2], current: 1) == [1, 9, 2, 8])
    }

    @Test func currentWindowComesFirst() {
        #expect(sort([1, 2, 3], elsewhere: [9], history: [9, 2], current: 2) == [2, 9, 1, 3])
    }

    @Test func minimizedWindowsComeLast() {
        #expect(sort([1], elsewhere: [2], tucked: [4, 5], history: [5, 1], current: 1) == [1, 2, 5, 4])
    }

    @Test func worksWithNothingOnScreen() {
        #expect(sort([], elsewhere: [2, 3], history: [3]) == [3, 2])
    }
}

@Suite struct SwitcherSelectionTests {
    @Test func startsInRange() {
        #expect(SwitcherSelection(count: 3, start: 1).index == 1)
        #expect(SwitcherSelection(count: 1, start: 1).index == 0)
        #expect(SwitcherSelection(count: 0, start: 1).index == 0)
    }

    @Test func goesAroundAtTheEnds() {
        var selection = SwitcherSelection(count: 3)
        selection.step(-1)
        #expect(selection.index == 2)
        selection.step(1)
        #expect(selection.index == 0)
        selection.step(-1, wraps: false)
        #expect(selection.index == 0)
        selection.step(5, wraps: false)
        #expect(selection.index == 2)
        var empty = SwitcherSelection(count: 0)
        empty.step(1)
        #expect(empty.index == 0)
    }

    @Test func movesBetweenRows() {
        // Three columns: 0 1 2 / 3 4
        var selection = SwitcherSelection(count: 5)
        selection.select(2)
        selection.stepRow(1, columns: 3)
        #expect(selection.index == 4)
        selection.stepRow(1, columns: 3)
        #expect(selection.index == 4)
        selection.stepRow(-1, columns: 3)
        #expect(selection.index == 1)
        selection.stepRow(-1, columns: 3)
        #expect(selection.index == 1)
    }

    @Test func staysInRangeWhenWindowsClose() {
        var selection = SwitcherSelection(count: 3)
        selection.select(2)
        selection.resize(to: 2)
        #expect(selection.index == 1)
        selection.resize(to: 0)
        #expect(selection.index == 0)
    }
}

@Suite struct SwitcherLayoutTests {
    private let screen = CGSize(width: 1300, height: 750)

    @Test func fewWindowsGetLargeTilesInOneRow() {
        let layout = SwitcherLayout(count: 3, style: .previews, available: screen)
        #expect(layout.columns == 3)
        #expect(layout.tile.width == 320)
    }

    @Test(arguments: SwitcherStyle.allCases, SwitcherSize.allCases)
    func alwaysFitsTheScreen(style: SwitcherStyle, size: SwitcherSize) {
        for available in [screen, CGSize(width: 400, height: 300)] {
            for count in [0, 1, 7, 20, 40, 300] {
                let layout = SwitcherLayout(count: count, style: style, size: size, available: available)
                #expect(layout.size.width <= available.width)
                #expect(layout.size.height <= available.height)
                #expect(layout.columns >= 1)
            }
        }
    }

    @Test func automaticTilesShrinkToFitMoreWindows() {
        #expect(SwitcherLayout(count: 30, style: .previews, available: screen).tile.width < 240)
        #expect(SwitcherLayout(count: 30, style: .previews, size: .large, available: screen).tile.width == 320)
    }

    @Test func titlesAreOneColumn() {
        #expect(SwitcherLayout(count: 12, style: .titles, available: screen).columns == 1)
    }
}

@Suite struct WindowPreviewTests {
    @Test func startsWithTheSelectedWindowAndItsNeighbors() {
        #expect(WindowPreviews.nearestFirst(Array(0..<5), to: 1) == [1, 2, 0, 3, 4])
        #expect(WindowPreviews.nearestFirst(Array(0..<3), to: 0) == [0, 1, 2])
        #expect(WindowPreviews.nearestFirst([Int](), to: 0).isEmpty)
    }
}

@Suite struct WindowFilterTests {
    private func window(
        _ id: CGWindowID, _ app: String, _ title: String = "", pid: pid_t = 1, place: WindowEntry.Place = .onScreen,
        x: CGFloat = 0
    ) -> WindowEntry {
        WindowEntry(
            id: id, pid: pid, appName: app, bundleID: "test.\(app)", title: title, place: place,
            frame: CGRect(x: x, y: 0, width: 100, height: 100))
    }

    /// Most recently used first.
    private var windows: [WindowEntry] {
        [
            window(1, "Safari", "News", pid: 1), window(2, "Xcode", "App.swift", pid: 2, x: 2000),
            window(3, "Safari", "Mail", pid: 1, place: .otherDesktop), window(4, "Notes", "List", pid: 3, place: .minimized),
            window(5, "Music", pid: 4, place: .noWindow),
        ]
    }

    private func ids(_ change: (inout WindowFilter) -> Void) -> [CGWindowID] {
        var filter = WindowFilter()
        change(&filter)
        return filter.apply(to: windows, current: 1).windows.map(\.id)
    }

    @Test func eachShortcutListsItsOwnWindows() {
        #expect(ids { _ in } == [1, 2, 3, 4, 5])
        #expect(ids { $0.scope = .app; $0.frontmost = 1 } == [1, 3])
        #expect(ids { $0.scope = .desktop } == [1, 2])
        let left = CGRect(x: 0, y: 0, width: 1500, height: 800), right = CGRect(x: 1500, y: 0, width: 1000, height: 800)
        #expect(ids { $0.scope = .display; $0.display = right; $0.displays = [left, right] } == [2])
        // Apps without windows aren't on any display, and have their own setting.
        #expect(ids { $0.includesOtherDisplays = false; $0.display = right; $0.displays = [left, right] } == [2, 5])
        #expect(ids { $0.includesOtherDisplays = false } == ids { _ in }) // The display isn't known.
    }

    @Test func windowsPartlyOffScreenStillBelongToADisplay() {
        let left = CGRect(x: 0, y: 0, width: 1500, height: 800), right = CGRect(x: 1500, y: 0, width: 1000, height: 800)
        var filter = WindowFilter()
        filter.scope = .display
        filter.displays = [left, right]
        let windows = [window(1, "Safari", x: -80), window(2, "Notes", x: 1420), window(3, "Mail", x: 2480)]
        filter.display = left
        #expect(filter.apply(to: windows, current: nil).windows.map(\.id) == [1, 2])
        filter.display = right
        #expect(filter.apply(to: windows, current: nil).windows.map(\.id) == [3])
    }

    @Test func leavesOutWindowsNotWorthSwitchingTo() {
        func isSwitchable(
            _ subrole: String?, title: String = "Title", role: String? = "AXWindow", main: Bool = false,
            fullScreen: Bool = false, layer: Int = 0, size: CGSize = CGSize(width: 500, height: 400)
        ) -> Bool {
            WindowScan.isSwitchable(
                .init(title: title, role: role, subrole: subrole, isMain: main, isFullScreen: fullScreen),
                layer: layer, size: size)
        }
        #expect(isSwitchable("AXStandardWindow", title: ""))
        #expect(isSwitchable("AXDialog"))
        #expect(!isSwitchable("AXDialog", title: ""))
        #expect(isSwitchable("AXDialog", title: "", main: true))
        #expect(!isSwitchable("AXFloatingWindow", main: true))
        // Apps that don't say what kind of window it is.
        #expect(isSwitchable(nil))
        #expect(isSwitchable("AXUnknown"))
        #expect(!isSwitchable("AXUnknown", title: ""))
        #expect(!isSwitchable("AXUnknown", size: CGSize(width: 80, height: 20)))
        #expect(!isSwitchable(nil, role: "AXGroup"))
        // Kept on top of other windows: a real window, then an overlay.
        #expect(isSwitchable("AXStandardWindow", main: true, layer: 3))
        #expect(isSwitchable("AXStandardWindow", fullScreen: true, layer: 3))
        #expect(!isSwitchable("AXStandardWindow", layer: 3))
    }

    @Test func settingsLeaveWindowsOut() {
        #expect(ids { $0.includesOtherDesktops = false } == [1, 2, 4, 5])
        #expect(ids { $0.includesMinimized = false } == [1, 2, 3, 5])
        #expect(ids { $0.hiddenApps = ["test.Safari"] } == [2, 4, 5])
        #expect(ids { $0.onePerApp = true } == [1, 2, 4, 5])
        // One window per app would leave nothing to switch between here.
        #expect(ids { $0.onePerApp = true; $0.scope = .app; $0.frontmost = 1 } == [1, 3])
    }

    @Test func startsOnTheWindowUsedBeforeInAnyOrder() {
        var filter = WindowFilter()
        #expect(filter.apply(to: windows, current: 1).start == 1)
        #expect(filter.apply(to: windows, current: nil).start == 0)
        filter.order = .app
        let byApp = filter.apply(to: windows, current: 1)
        #expect(byApp.windows.map(\.id) == [5, 4, 1, 3, 2])
        #expect(byApp.start == 4)
        filter.order = .title
        #expect(filter.apply(to: windows, current: 1).windows.map(\.id) == [2, 4, 3, 5, 1])
        #expect(filter.apply(to: [], current: 1).start == 0)
    }

    @Test func keepsPlacesWhenSomethingChanges() {
        let changed = [window(9, "New"), window(4, "Notes"), window(1, "Safari"), window(2, "Xcode")]
        #expect(WindowFilter.keepOrder(of: windows, in: changed).map(\.id) == [1, 2, 4, 9])
    }

    @Test func searchFindsTitlesAndApps() {
        let windows = [
            window(1, "Safari", "Résumé tips"), window(2, "Visual Studio Code", "main.ts"),
            window(3, "Notes", "Presume"), window(4, "Safari", "Code review"),
        ]
        func search(_ query: String) -> [CGWindowID] { WindowSearch.filter(windows, query: query).map(\.id) }
        #expect(search(" ") == [1, 2, 3, 4])
        #expect(search("resume") == [1, 3])
        #expect(search("sum") == [1, 3])
        #expect(search("code") == [2, 4])
        #expect(search("SAF code") == [4])
        #expect(search("vsc") == [2])
        #expect(search("ts") == [2])
        #expect(search("zzz").isEmpty)
    }

    @Test func wordStartsComeFirst() {
        let windows = [window(1, "Notes", "barcode"), window(2, "Notes", "code")]
        #expect(WindowSearch.filter(windows, query: "code").map(\.id) == [2, 1])
    }
}
