import CoreGraphics
import Foundation

/// Picks and orders the windows to show.
public struct WindowFilter: Sendable {
    public var scope = SwitcherScope.all
    public var order = SwitcherOrder.recent
    public var includesOtherDesktops = true
    /// Off lists only the windows on `display`, whatever the scope.
    public var includesOtherDisplays = true
    public var includesMinimized = true
    public var onePerApp = false
    public var hiddenApps: Set<String> = []
    /// The app in front, for `SwitcherScope.app`.
    public var frontmost: pid_t?
    /// The display to list, in the coordinates macOS uses for windows.
    public var display: CGRect?
    /// Every display. Decides where a window belongs when it's partly off screen or across two of them.
    public var displays: [CGRect] = []

    public init() {}

    /// - Parameters:
    ///   - windows: most recently used first.
    ///   - current: the window in use now.
    /// - Returns: the windows to show, and which to start on: the one used before the current one.
    public func apply(to windows: [WindowEntry], current: CGWindowID?) -> (windows: [WindowEntry], start: Int) {
        var result = windows.filter(includes)
        if onePerApp, scope != .app {
            var seen: Set<pid_t> = []
            result = result.filter { seen.insert($0.pid).inserted }
        }
        let start = result.count > 1 && result[0].id == current ? result[1].id : result.first?.id
        func sort(_ name: (WindowEntry) -> String) {
            // Keeps the recent order between equal names.
            result = result.enumerated().sorted {
                let order = name($0.element).localizedStandardCompare(name($1.element))
                return order == .orderedSame ? $0.offset < $1.offset : order == .orderedAscending
            }.map(\.element)
        }
        switch order {
        case .recent: break
        case .app: sort(\.appName)
        case .title: sort(\.title)
        }
        return (result, result.firstIndex { $0.id == start } ?? 0)
    }

    private func includes(_ window: WindowEntry) -> Bool {
        if let bundleID = window.bundleID, hiddenApps.contains(bundleID) { return false }
        switch window.place {
        case .onScreen: break
        case .otherDesktop: guard includesOtherDesktops else { return false }
        case .minimized, .hidden: guard includesMinimized else { return false }
        case .noWindow: return scope == .all
        }
        if scope == .display || !includesOtherDisplays, let display,
           let index = WindowGeometry.display(of: window.frame, in: displays), displays[index] != display { return false }
        switch scope {
        case .all, .display: return true
        case .app: return window.pid == frontmost
        case .desktop: return window.place == .onScreen
        }
    }

    /// After a change, such as a window closing, keeps the others where they were. New ones go last.
    public static func keepOrder(of old: [WindowEntry], in new: [WindowEntry]) -> [WindowEntry] {
        let positions = Dictionary(zip(old.map(\.id), old.indices), uniquingKeysWith: min)
        return new.enumerated().sorted {
            (positions[$0.element.id] ?? .max, $0.offset) < (positions[$1.element.id] ?? .max, $1.offset)
        }.map(\.element)
    }
}

/// Finds windows by what's typed.
public enum WindowSearch {
    /// Every word has to be in the title or the app's name. Matches at the start of a word come first.
    public static func filter(_ windows: [WindowEntry], query: String) -> [WindowEntry] {
        let words = plain(query).split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return windows }
        var best: [WindowEntry] = [], others: [WindowEntry] = []
        for window in windows {
            let text = plain(window.appName + " " + window.title)
            let parts = text.split { !$0.isLetter && !$0.isNumber }
            let initials = String(plain(window.appName).split(separator: " ").compactMap(\.first))
            if words.allSatisfy({ word in parts.contains { $0.hasPrefix(word) } || initials.hasPrefix(word) }) {
                best.append(window)
            } else if words.allSatisfy({ text.contains($0) }) {
                others.append(window)
            }
        }
        return best + others
    }

    /// Ignores upper and lower case, and accents.
    private static func plain(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}
