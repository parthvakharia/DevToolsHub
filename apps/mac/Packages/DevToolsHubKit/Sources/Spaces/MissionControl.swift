import AppKit
import Foundation

/// The row of Spaces along the top of one display in Mission Control. In global coordinates, with y going down.
public struct MissionControlBar: Equatable, Sendable {
    public let displayFrame: CGRect
    public let frame: CGRect
    /// Each Space as macOS reports it, in order: its picture, or only its label while the bar is small.
    public let spaces: [CGRect]

    public init(displayFrame: CGRect, frame: CGRect, spaces: [CGRect]) {
        self.displayFrame = displayFrame
        self.frame = frame
        self.spaces = spaces
    }

    /// WindowManager, which draws Mission Control since macOS 27, gives the center of each Space where the
    /// corner should be, and always the size of its picture with the label and the space around them.
    /// This turns those into what the Dock gave before.
    init(displayFrame: CGRect, frame: CGRect, windowManagerSpaces: [CGRect]) {
        let hasPictures = frame.height > 80
        self.init(displayFrame: displayFrame, frame: frame, spaces: windowManagerSpaces.map { space in
            guard hasPictures else {
                // About as wide as "Desktop 1".
                return CGRect(x: space.minX - 33, y: frame.midY - 12, width: 66, height: 24)
            }
            let corner = CGPoint(x: space.minX - space.width / 2, y: space.minY - space.height / 2)
            // 15 points around the picture, and 24 below it for the label.
            return CGRect(x: corner.x + 15, y: corner.y + 15, width: space.width - 30, height: space.height - 39)
        })
    }

    /// Where a name goes so that it covers macOS's own label.
    public struct Spot: Equatable, Sendable {
        public let center: CGPoint
        public let height: CGFloat
        /// Narrower than this and macOS's label would show at the sides.
        public let minWidth: CGFloat
        /// Wider than this and it would reach the next label.
        public let maxWidth: CGFloat
    }

    /// Nil for a Space being dragged out of the bar.
    public func spot(at index: Int, isFullScreen: Bool) -> Spot? {
        let space = spaces[index]
        let nearest = spaces.indices.filter { $0 != index }.map { abs(spaces[$0].midX - space.midX) }.min()
        // Until the pointer reaches the bar, it only has labels. The Dock reports those above the screen,
        // as if the bar were still hidden, so only their x is used.
        if space.height < 36 {
            // Labels are closer together on macOS 27. There, covering macOS's label matters more than the gap.
            let nearest = nearest ?? 244
            let maxWidth = max(nearest - 4, min(nearest - 1, space.width + 22), 0)
            return Spot(center: CGPoint(x: space.midX, y: frame.midY), height: 24,
                        minWidth: min(space.width + 20, maxWidth), maxWidth: maxWidth)
        }
        guard space.midY > frame.minY, space.maxY < frame.maxY else { return nil }
        let maxWidth = max((nearest ?? 246) - 6, 0)
        // Under a full-screen app is the app's name, which can be as wide as the picture.
        return Spot(center: CGPoint(x: space.midX, y: (space.maxY + frame.maxY) / 2), height: 22,
                    minWidth: min(isFullScreen ? space.width : 80, maxWidth), maxWidth: maxWidth)
    }
}

/// One look at the Dock.
enum MissionControlReading: Equatable, Sendable {
    case open([MissionControlBar])
    case closed
    /// The Dock was too busy to answer, which says nothing about Mission Control.
    case unknown
}

/// Decides what to do with each look at the Dock while Mission Control is open.
struct MissionControlSession {
    enum Step: Equatable {
        case show([MissionControlBar]), wait, finish
    }

    private var last: [MissionControlBar]?
    private var lastShown = Date.distantPast
    private var lastOpen: Date
    private var lastAnswer: Date
    private var closing: Date?
    /// How long the bar takes to grow or shrink after its new size is given.
    private let settles: TimeInterval
    private var heights: [CGFloat]?
    private var settled = Date.distantPast

    init(at now: Date, settles: TimeInterval = 0) {
        self.settles = settles
        lastOpen = now
        lastAnswer = now
    }

    mutating func saidClosed(at now: Date) {
        closing = now
        last = nil
    }

    mutating func reopened() { closing = nil }

    mutating func next(_ reading: MissionControlReading, at now: Date) -> Step {
        switch reading {
        case .unknown:
            return now.timeIntervalSince(lastAnswer) > 5 ? .finish : .wait
        case .closed:
            lastAnswer = now
            heights = nil
            if last != nil {
                last = nil
                return .show([])
            }
            return now.timeIntervalSince(lastOpen) > 1 ? .finish : .wait
        case .open(let bars):
            lastAnswer = now
            lastOpen = now
            // Gives the closing animation time to finish. Still there after that means it didn't close.
            if let closing, now.timeIntervalSince(closing) < 0.6 { return .wait }
            closing = nil
            if settles > 0 {
                let old = heights
                heights = bars.map(\.frame.height)
                if let old, old != heights {
                    settled = now.addingTimeInterval(settles)
                    last = nil
                    return .show([])
                }
                if now < settled { return .wait }
            }
            // Again now and then without a change, since the list of Spaces can be a moment behind the bar.
            guard bars != last || now.timeIntervalSince(lastShown) > 0.25 else { return .wait }
            last = bars
            lastShown = now
            return .show(bars)
        }
    }
}

/// Says when Mission Control opens and closes, and where its Spaces are. macOS describes it to accessibility
/// tools, so this needs the Accessibility permission. It only reads; nothing in Mission Control is changed.
///
/// Up to macOS 26 the Dock draws Mission Control and announces when it opens. Since macOS 27 WindowManager
/// draws it, nothing is announced, and positions are given differently.
@MainActor
public final class MissionControlWatcher {
    /// Called with the bars on every display when they change and a few times a second, and with none when
    /// it closes.
    public var onChange: ([MissionControlBar]) -> Void = { _ in }

    /// Whether macOS says when Mission Control opens. Otherwise this has to keep looking.
    private let isAnnounced: Bool
    /// The app that draws Mission Control.
    private let owner: String
    private var source: pid_t?
    private var observer: AXObserver?
    private var sourceExit: DispatchSourceProcess?
    private var follow: Task<Void, Never>?
    private var session: MissionControlSession
    private static let opened = ["AXExposeShowAllWindows", "AXExposeShowFrontWindows"]
    private static let closed = ["AXExposeExit", "AXExposeShowDesktop"]

    public convenience init() {
        if ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 27 {
            self.init(isAnnounced: true, owner: "com.apple.dock")
        } else {
            self.init(isAnnounced: false, owner: "com.apple.WindowManager")
        }
    }

    init(isAnnounced: Bool, owner: String) {
        self.owner = owner
        self.isAnnounced = isAnnounced
        session = MissionControlSession(at: .distantPast)
    }

    public var isRunning: Bool { source != nil }

    /// Does nothing when already running, or without the permission.
    public func start() {
        guard source == nil, AXIsProcessTrusted() else { return }
        guard let process = NSRunningApplication.runningApplications(withBundleIdentifier: owner).first?.processIdentifier
        else { return }
        if isAnnounced {
            guard observe(process) else { return }
        }
        source = process
        restartWhenExits(process)
        if !isAnnounced { begin() }
    }

    public func stop() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        sourceExit?.cancel()
        sourceExit = nil
        source = nil
        end()
    }

    private func observe(_ process: pid_t) -> Bool {
        var created: AXObserver?
        let callback: AXObserverCallback = { _, _, name, context in
            guard let context else { return }
            let watcher = Unmanaged<MissionControlWatcher>.fromOpaque(context).takeUnretainedValue()
            let name = name as String
            // Added to the main run loop below, so it's called on the main thread.
            MainActor.assumeIsolated { watcher.received(name) }
        }
        guard AXObserverCreate(process, callback, &created) == .success, let created else { return false }
        let app = AXUIElementCreateApplication(process)
        let context = Unmanaged.passUnretained(self).toOpaque()
        for name in Self.opened + Self.closed {
            guard AXObserverAddNotification(created, app, name as CFString, context) == .success else { return false }
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
        observer = created
        return true
    }

    /// The Dock sometimes restarts, such as after changing some settings.
    private func restartWhenExits(_ process: pid_t) {
        let exit = DispatchSource.makeProcessSource(identifier: process, eventMask: .exit, queue: .main)
        exit.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.stop()
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(2))
                    self?.start()
                }
            }
        }
        exit.resume()
        sourceExit = exit
    }

    /// These only say when to start looking. Whether it's open is decided by what's there, since macOS can
    /// say it closed when it didn't, such as when a swipe is started and taken back.
    func received(_ name: String) {
        guard observer != nil else { return }
        if Self.opened.contains(name) {
            session.reopened()
            if follow == nil { begin() }
        } else if follow != nil {
            session.saidClosed(at: Date())
            onChange([])
        }
    }

    private func end() {
        guard follow != nil else { return }
        follow?.cancel()
        follow = nil
        onChange([])
    }

    /// The bar grows when the pointer reaches it, and Spaces can be added, removed and dragged. macOS doesn't
    /// say when, so this looks again and again: often while Mission Control is open, and a few times a second
    /// to notice it opening where macOS doesn't announce that.
    private func begin() {
        guard let source else { return }
        // Where WindowManager draws it, new positions are given before the bar has finished growing.
        let settles = isAnnounced ? 0 : 0.5
        session = MissionControlSession(at: Date(), settles: settles)
        follow = Task { [weak self] in
            while !Task.isCancelled {
                let reading = await Task.detached(priority: .userInitiated) { Self.read(source) }.value
                guard !Task.isCancelled, let self else { return }
                switch session.next(reading, at: Date()) {
                case .show(let bars): onChange(bars)
                case .wait: break
                case .finish:
                    if isAnnounced { return end() }
                    onChange([])
                    session = MissionControlSession(at: Date(), settles: settles)
                }
                if case .open = reading {
                    try? await Task.sleep(for: .milliseconds(50))
                } else {
                    try? await Task.sleep(for: .milliseconds(isAnnounced ? 50 : 200), tolerance: .milliseconds(50))
                }
            }
        }
    }

    private nonisolated static func read(_ source: pid_t) -> MissionControlReading {
        let app = AXUIElementCreateApplication(source)
        AXUIElementSetMessagingTimeout(app, 0.5)
        guard var displays = children(of: app) else { return .unknown }
        // The Dock puts the displays in a group. WindowManager doesn't.
        let group = displays.first { identifier(of: $0) == "mc" }
        if let group {
            guard let inside = children(of: group) else { return .unknown }
            displays = inside
        }
        displays = displays.filter { identifier(of: $0) == "mc.display" }
        if group == nil, displays.isEmpty { return .closed }
        var bars: [MissionControlBar] = []
        for display in displays {
            guard let parts = children(of: display) else { return .unknown }
            // Last in WindowManager's list, after every window.
            guard let bar = parts.last(where: { identifier(of: $0) == "mc.spaces" }) else { continue }
            guard let list = children(of: bar)?.first(where: { identifier(of: $0) == "mc.spaces.list" }),
                  let elements = children(of: list), let displayFrame = frame(of: display), let barFrame = frame(of: bar)
            else { return .unknown }
            let spaces = elements.compactMap(frame(of:))
            // One missing would put the names after it on the wrong Spaces.
            guard spaces.count == elements.count else { return .unknown }
            bars.append(group == nil
                ? MissionControlBar(displayFrame: displayFrame, frame: barFrame, windowManagerSpaces: spaces)
                : MissionControlBar(displayFrame: displayFrame, frame: barFrame, spaces: spaces))
        }
        return .open(bars)
    }

    private nonisolated static func value(_ attribute: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
    }

    /// Nil when it didn't answer.
    private nonisolated static func children(of element: AXUIElement) -> [AXUIElement]? {
        var value: CFTypeRef?
        switch AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) {
        case .success: return value as? [AXUIElement] ?? []
        case .noValue, .attributeUnsupported: return []
        default: return nil
        }
    }

    private nonisolated static func identifier(of element: AXUIElement) -> String? {
        value(kAXIdentifierAttribute, of: element) as? String
    }

    private nonisolated static func frame(of element: AXUIElement) -> CGRect? {
        guard let position = value(kAXPositionAttribute, of: element), CFGetTypeID(position) == AXValueGetTypeID(),
              let size = value(kAXSizeAttribute, of: element), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var frame = CGRect.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &frame.origin),
              AXValueGetValue(size as! AXValue, .cgSize, &frame.size) else { return nil }
        return frame
    }
}
