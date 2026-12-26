import AppKit

/// One window in the switcher.
public struct WindowEntry: Identifiable, Sendable {
    public enum Place: Sendable {
        case onScreen, otherDesktop, minimized, hidden
        /// An app that's open without any windows.
        case noWindow
    }

    public let id: CGWindowID
    public let pid: pid_t
    public let appName: String
    public let bundleID: String?
    public let title: String
    public let place: Place
    /// Measured from the top left of the main display.
    public let frame: CGRect
    /// For taking a picture. Nil without a window.
    public var pictureTarget: WindowPreviews.Target? { place == .noWindow ? nil : .init(id: id, size: frame.size) }
    /// Nil for our own windows, and for windows we can only reach by opening their app.
    let window: AXWindow?

    init(
        id: CGWindowID, pid: pid_t, appName: String, bundleID: String? = nil, title: String, place: Place,
        frame: CGRect = .zero, window: AXWindow? = nil
    ) {
        self.id = id
        self.pid = pid
        self.appName = appName
        self.title = title.isEmpty ? appName : title
        self.bundleID = bundleID
        self.place = place
        self.frame = frame
        self.window = window
    }

    /// Whether the command was sent. The app can still refuse, or ask about unsaved changes first.
    @MainActor
    public func perform(_ command: WindowCommand) -> Bool {
        let app = NSRunningApplication(processIdentifier: pid)
        switch command {
        case .hide:
            guard let app else { return false }
            return app.isHidden ? app.unhide() : app.hide()
        case .quit:
            // Finder can't really quit: macOS opens it again.
            return bundleID != AXWindow.finder && app?.terminate() == true
        case .close, .minimize, .fullScreen:
            guard let window else { return false }
            Task.detached(priority: .userInitiated) {
                switch command {
                case .close: window.close()
                case .minimize:
                    if window.isFullScreen {
                        // macOS ignores minimizing until the window has left full screen.
                        window.setFullScreen(false)
                        try? await Task.sleep(for: .seconds(1))
                    }
                    window.setMinimized(place != .minimized)
                default: window.setFullScreen(!window.isFullScreen)
                }
            }
            return true
        }
    }

    public func focus() {
        if place == .noWindow, let url = NSRunningApplication(processIdentifier: pid)?.bundleURL {
            // Like clicking it in the Dock, so most apps open a new window.
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            return
        }
        Task.detached(priority: .userInitiated) {
            if let window { window.focus(pid: pid) } else { AXWindow.activate(pid: pid) }
        }
    }
}

/// Keeps track of open windows and the order they were used in.
///
/// Accessibility lists only the windows on the current desktop, so we remember each window the first
/// time we see it. That lets us go straight to it later from another desktop.
@MainActor
public final class WindowCatalog {
    /// Our own windows. Asking ourselves through Accessibility would make the app wait for itself.
    public struct OwnWindow: Sendable {
        let id: CGWindowID
        let title: String
        let isMinimized: Bool

        public init(id: CGWindowID, title: String, isMinimized: Bool) {
            self.id = id
            self.title = title
            self.isMinimized = isMinimized
        }
    }

    /// Also list apps that are open without any windows.
    public var listsAppsWithoutWindows = false

    /// Called with every window that exists, each time they're looked up.
    public var onLook: (Set<CGWindowID>) -> Void = { _ in }
    /// Called after a change of app or desktop, with the windows to switch to and the one in use.
    public var onChange: ([WindowEntry], CGWindowID?) -> Void = { _, _ in }

    private let ownWindows: @MainActor () -> [OwnWindow]
    private var known: [CGWindowID: AXWindow] = [:]
    private var history: [CGWindowID] = []
    private var observers: [any NSObjectProtocol] = []
    private var refresh: Task<Void, Never>?

    public init(ownWindows: @escaping @MainActor () -> [OwnWindow]) {
        self.ownWindows = ownWindows
        AXWindow.limitWaiting()
    }

    /// Watches for changes of app and desktop, to learn which windows exist and which was used last.
    public func start() {
        guard observers.isEmpty else { return }
        let names = [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification]
        observers = names.map { name in
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.lookSoon() }
            }
        }
        lookSoon()
    }

    public func stop() {
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers = []
        refresh?.cancel()
        known = [:]
        history = []
    }

    /// Every window, most recently used first, and the one in use now.
    public func load() -> (windows: [WindowEntry], current: CGWindowID?) {
        refresh?.cancel()
        let scan = WindowScan.run(request())
        apply(scan)
        let ids = WindowOrder.sort(
            // Always-on-top windows are in front whether or not they were used, so their place says nothing.
            onScreen: scan.ids(.onScreen).filter { !scan.floating.contains($0) || $0 == scan.current },
            elsewhere: scan.ids(.otherDesktop) + scan.ids(.onScreen).filter { scan.floating.contains($0) && $0 != scan.current },
            tucked: scan.ids(.minimized) + scan.ids(.hidden), history: history, current: scan.current)
            + scan.ids(.noWindow)
        let entries = Dictionary(scan.entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return (ids.compactMap { entries[$0] }, scan.current)
    }

    /// Call when a window is chosen, since macOS takes a moment to report the change.
    public func markUsed(_ id: CGWindowID) {
        history.removeAll { $0 == id }
        history.insert(id, at: 0)
    }

    private func request() -> WindowScan.Request {
        let regular = listsAppsWithoutWindows
            ? NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map(\.processIdentifier) : []
        return WindowScan.Request(
            known: known, own: ownWindows(), frontmost: NSWorkspace.shared.frontmostApplication?.processIdentifier,
            appsToAlwaysList: Set(regular))
    }

    /// Looks at the windows again in a moment.
    public func lookSoon() {
        refresh?.cancel()
        refresh = Task { [weak self] in
            // Lets the desktop animation finish, and combines changes that come together.
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled, let request = self?.request() else { return }
            let scan = await Task.detached(priority: .utility) { WindowScan.run(request) }.value
            guard !Task.isCancelled else { return }
            self?.apply(scan)
            self?.onChange(scan.entries, scan.current)
        }
    }

    private func apply(_ scan: WindowScan) {
        known = scan.known
        history.removeAll { !scan.existing.contains($0) }
        if let current = scan.current { markUsed(current) }
        onLook(scan.existing)
    }
}

/// One look at every open window.
struct WindowScan: Sendable {
    struct Request: Sendable {
        let known: [CGWindowID: AXWindow]
        let own: [WindowCatalog.OwnWindow]
        let frontmost: pid_t?
        /// Listed even when they have no windows.
        let appsToAlwaysList: Set<pid_t>
    }

    private(set) var entries: [WindowEntry] = []
    private(set) var known: [CGWindowID: AXWindow] = [:]
    private(set) var existing: Set<CGWindowID> = []
    private(set) var current: CGWindowID?
    /// Kept above other windows by their app.
    private(set) var floating: Set<CGWindowID> = []

    /// In the order macOS gave them, so on-screen windows are front to back.
    func ids(_ place: WindowEntry.Place) -> [CGWindowID] { entries.filter { $0.place == place }.map(\.id) }

    /// What macOS says about a window without asking its app.
    private struct Listed: Sendable {
        let id: CGWindowID
        let pid: pid_t
        let frame: CGRect
        let title: String // Empty without the Screen Recording permission.
        /// 0 for normal windows, more for ones kept on top.
        let layer: Int
        /// Some apps keep windows around that can't be seen, such as Outlook's reminders.
        let isTransparent: Bool

        init?(_ info: [String: Any]) {
            guard let layer = info[kCGWindowLayer as String] as? Int,
                  (0..<Int(CGWindowLevelForKey(.dockWindow))).contains(layer), // Not menus, the Dock or the desktop.
                  let id = info[kCGWindowNumber as String] as? CGWindowID,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = info[kCGWindowBounds as String] as? [String: CGFloat] else { return nil }
            self.id = id
            self.pid = pid
            frame = CGRect(
                x: bounds["X"] ?? 0, y: bounds["Y"] ?? 0, width: bounds["Width"] ?? 0, height: bounds["Height"] ?? 0)
            title = info[kCGWindowName as String] as? String ?? ""
            self.layer = layer
            isTransparent = info[kCGWindowAlpha as String] as? Double == 0
        }

        static func all(_ option: CGWindowListOption) -> [Listed] {
            let list = CGWindowListCopyWindowInfo([option, .excludeDesktopElements], kCGNullWindowID)
            return (list as? [[String: Any]] ?? []).compactMap(Listed.init)
        }

        var isLargeEnough: Bool { frame.width >= 200 && frame.height >= 150 }
    }

    private struct AppResult: Sendable {
        var entries: [WindowEntry] = []
        var known: [CGWindowID: AXWindow] = [:]
    }

    static func run(_ request: Request) -> WindowScan {
        let onScreen = Listed.all(.optionOnScreenOnly)
        let all = Listed.all(.optionAll)
        let visible = Set(onScreen.map(\.id))
        // More than one when each display has its own desktops.
        let visibleSpaces = onScreen.reduce(into: Set([PrivateAPI.activeSpace()].compactMap(\.self))) {
            $0.formUnion(PrivateAPI.spaces(of: $1.id))
        }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        var listedByApp = Dictionary(grouping: all.filter { $0.pid != ownPID }, by: \.pid)
        for pid in request.appsToAlwaysList where pid != ownPID && listedByApp[pid] == nil { listedByApp[pid] = [] }
        let apps = listedByApp.map { ($0.key, $0.value) }

        // Asks every app at once, so one slow app doesn't hold up the rest.
        let results = Collected<AppResult>()
        DispatchQueue.concurrentPerform(iterations: apps.count) { index in
            let (pid, listed) = apps[index]
            results.add(inspect(
                pid: pid, listed: listed, visible: visible, visibleSpaces: visibleSpaces, known: request.known,
                isAlwaysListed: request.appsToAlwaysList.contains(pid)))
        }

        var scan = WindowScan()
        scan.existing = Set(all.map(\.id))
        for result in results.items {
            scan.entries += result.entries
            scan.known.merge(result.known) { first, _ in first }
        }
        let frames = Dictionary(all.map { ($0.id, $0.frame) }, uniquingKeysWith: { first, _ in first })
        scan.entries += request.own.map { own in
            WindowEntry(
                id: own.id, pid: ownPID, appName: "DevTools Hub", bundleID: Bundle.main.bundleIdentifier, title: own.title,
                place: own.isMinimized ? .minimized : visible.contains(own.id) ? .onScreen : .otherDesktop,
                frame: frames[own.id] ?? .zero)
        }
        scan.existing.formUnion(scan.entries.map(\.id))
        let positions = Dictionary(zip(onScreen.map(\.id), onScreen.indices), uniquingKeysWith: min)
        scan.entries.sort { (positions[$0.id] ?? .max, $0.id) < (positions[$1.id] ?? .max, $1.id) }
        scan.floating = Set(all.filter { $0.layer > 0 }.map(\.id))
        let inFront = scan.entries.filter { $0.place == .onScreen && $0.pid == request.frontmost }
        scan.current = (inFront.first { !scan.floating.contains($0.id) } ?? inFront.first)?.id
        return scan
    }

    private static func inspect(
        pid: pid_t, listed: [Listed], visible: Set<CGWindowID>, visibleSpaces: Set<UInt64>,
        known: [CGWindowID: AXWindow], isAlwaysListed: Bool
    ) -> AppResult {
        var result = AppResult()
        guard let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy != .prohibited else {
            return result
        }
        let appName = app.localizedName ?? "App"
        let listedByID = Dictionary(listed.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func add(_ id: CGWindowID, title: String, place: WindowEntry.Place, window: AXWindow?) {
            result.entries.append(WindowEntry(
                id: id, pid: pid, appName: appName, bundleID: app.bundleIdentifier,
                // Chrome's web apps give Accessibility no title, but macOS can know it.
                title: title.isEmpty ? listedByID[id]?.title ?? "" : title, place: place,
                frame: listedByID[id]?.frame ?? .zero, window: window))
        }

        let windows = AXWindow.windows(of: pid)
        var inspected: Set<CGWindowID> = []
        for window in windows ?? [] {
            guard let id = window.id, inspected.insert(id).inserted, let details = window.details() else { continue }
            let item = listedByID[id]
            guard isSwitchable(details, layer: item?.layer ?? 0, size: item?.frame.size ?? .zero) else { continue }
            if item?.isTransparent == true, !details.isMinimized, !app.isHidden { continue }
            result.known[id] = window
            if app.isHidden {
                add(id, title: details.title, place: .hidden, window: window)
            } else if details.isMinimized {
                add(id, title: details.title, place: .minimized, window: window)
            } else if visible.contains(id) {
                add(id, title: details.title, place: .onScreen, window: window)
            } else if !PrivateAPI.spaces(of: id).isEmpty {
                add(id, title: details.title, place: .otherDesktop, window: window)
            }
        }

        for item in listed where !inspected.contains(item.id) && item.layer == 0 && !item.isTransparent {
            if visible.contains(item.id) {
                // The app isn't answering. Still list its windows, so you can get to it.
                if windows == nil, item.isLargeEnough {
                    if let window = known[item.id] { result.known[item.id] = window }
                    add(item.id, title: item.title, place: .onScreen, window: known[item.id])
                }
                continue
            }
            let spaces = PrivateAPI.spaces(of: item.id)
            guard !spaces.isEmpty, spaces.isDisjoint(with: visibleSpaces) else { continue }
            if let window = known[item.id], let details = window.details() {
                result.known[item.id] = window
                add(item.id, title: details.title, place: app.isHidden ? .hidden : .otherDesktop, window: window)
            } else if item.isLargeEnough {
                // On a desktop you haven't visited since turning this on.
                add(item.id, title: item.title, place: app.isHidden ? .hidden : .otherDesktop, window: nil)
            }
        }
        // Finder is always open, so it would always be there. Windows get low numbers, so these don't clash.
        if isAlwaysListed, windows != nil, result.entries.isEmpty, app.bundleIdentifier != AXWindow.finder {
            add(.max - CGWindowID(pid), title: appName, place: .noWindow, window: nil)
        }
        return result
    }

    /// Leaves out palettes, pop-ups and other windows that aren't worth switching to.
    static func isSwitchable(_ details: AXWindow.Details, layer: Int, size: CGSize) -> Bool {
        if [kAXFloatingWindowSubrole, kAXSystemDialogSubrole, kAXSystemFloatingWindowSubrole].contains(details.subrole) {
            return false
        }
        // Above other windows, apps put panels and overlays as well as real windows, and call them all the same.
        // Only a real one can be the app's main window.
        if layer != 0, !details.isMain, !details.isFullScreen { return false }
        if details.role == kAXWindowRole, details.isMain { return true }
        if details.subrole == kAXStandardWindowSubrole { return true }
        guard !details.title.isEmpty else { return false }
        if details.subrole == kAXDialogSubrole { return true }
        // Some apps draw their own windows and don't say what kind they are.
        return details.role == kAXWindowRole && size.width >= 100 && size.height >= 50
    }
}

/// Gathers results from several threads.
private final class Collected<Item: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Item] = []

    func add(_ item: Item) { lock.withLock { storage.append(item) } }
    var items: [Item] { lock.withLock { storage } }
}
