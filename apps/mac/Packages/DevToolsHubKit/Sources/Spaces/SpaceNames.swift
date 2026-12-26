import Foundation
import Observation

/// Names for Spaces and how they are shown. Watches for Space changes and says when you arrive on one.
@MainActor
@Observable
public final class SpaceNames {
    enum Key {
        static let names = "spaces.names"
        static let colors = "spaces.colors"
        static let showsOverlay = "spaces.showsOverlay"
        static let position = "spaces.position"
        static let duration = "spaces.duration"
        static let size = "spaces.size"
        static let showsInMenuBar = "spaces.showsInMenuBar"
        static let showsInMissionControl = "spaces.showsInMissionControl"
    }

    public static let durationRange: ClosedRange<Double> = 0.5...5

    /// Every display's Spaces, as of the last check.
    public private(set) var displays: [DisplaySpaces] = []
    /// False when macOS didn't give the list of Spaces.
    public private(set) var isAvailable = true
    /// Names for full-screen Spaces, from the app in front when you were last there. Not saved.
    public private(set) var appNames: [String: String] = [:]
    /// Keyed by Space UUID.
    public private(set) var names: [String: String]
    /// Keyed by Space UUID. Those without one use the system's text color.
    public private(set) var colors: [String: SpaceColor]

    public var showsOverlay: Bool { didSet { defaults.set(showsOverlay, forKey: Key.showsOverlay) } }
    public var position: OverlayPosition { didSet { defaults.set(position.rawValue, forKey: Key.position) } }
    /// Seconds the name stays before fading.
    public var duration: Double {
        didSet {
            let clamped = min(max(duration, Self.durationRange.lowerBound), Self.durationRange.upperBound)
            if clamped != duration { duration = clamped } // Doesn't call didSet again.
            defaults.set(duration, forKey: Key.duration)
        }
    }
    public var size: OverlaySize { didSet { defaults.set(size.rawValue, forKey: Key.size) } }
    public var showsInMenuBar: Bool {
        didSet {
            defaults.set(showsInMenuBar, forKey: Key.showsInMenuBar)
            onChange()
        }
    }

    /// Off until you choose it, since it needs the Accessibility permission.
    public var showsInMissionControl: Bool {
        didSet {
            defaults.set(showsInMissionControl, forKey: Key.showsInMissionControl)
            onMissionControlChange()
        }
    }

    /// Called when names in Mission Control are turned on or off.
    @ObservationIgnored public var onMissionControlChange: () -> Void = {}
    /// Called with the Space you arrived on and its display.
    @ObservationIgnored public var onArrive: (SpaceInfo) -> Void = { _ in }
    /// Called when the current Space or its name changes, such as to update the menu bar.
    @ObservationIgnored public var onChange: () -> Void = {}

    @ObservationIgnored private let reader: SpaceReading
    @ObservationIgnored private let defaults: UserDefaults
    public init(reader: SpaceReading, defaults: UserDefaults = .standard) {
        self.reader = reader
        self.defaults = defaults
        names = (defaults.dictionary(forKey: Key.names) as? [String: String]) ?? [:]
        colors = (defaults.dictionary(forKey: Key.colors) as? [String: String] ?? [:]).compactMapValues(SpaceColor.init(rawValue:))
        showsOverlay = defaults.object(forKey: Key.showsOverlay) as? Bool ?? true
        position = OverlayPosition(rawValue: defaults.string(forKey: Key.position) ?? "") ?? .center
        let savedDuration = defaults.double(forKey: Key.duration)
        duration = savedDuration == 0 ? 1.5 : min(max(savedDuration, Self.durationRange.lowerBound), Self.durationRange.upperBound)
        size = OverlaySize(rawValue: defaults.string(forKey: Key.size) ?? "") ?? .medium
        showsInMenuBar = defaults.bool(forKey: Key.showsInMenuBar)
        showsInMissionControl = defaults.bool(forKey: Key.showsInMissionControl)
        refresh(announces: false)
    }

    /// The Space you're on. macOS says which one is active; with several displays, that is the one
    /// you're using. If it doesn't say, the current Space of the first display.
    public var current: SpaceInfo? {
        if let activeID, let space = displays.lazy.flatMap(\.spaces).first(where: { $0.managedID == activeID }) {
            return space
        }
        return displays.first?.current
    }

    @ObservationIgnored private var activeID: Int?
    /// The Space last announced. Only switches change it, so a quiet refresh in between, such as when
    /// opening the menu, can't swallow the next arrival.
    @ObservationIgnored private var announcedUUID: String?

    /// The name to show: yours, else the app for a full-screen Space, else "Desktop 2".
    public func name(for space: SpaceInfo) -> String {
        if let name = names[space.uuid], !name.isEmpty { return name }
        if space.isFullScreen { return appNames[space.uuid] ?? "Full-Screen App" }
        return "Desktop \(space.number ?? 0)"
    }

    /// The name you gave it, or empty.
    public func customName(for space: SpaceInfo) -> String { names[space.uuid] ?? "" }

    /// An empty name goes back to the default, such as "Desktop 2".
    public func rename(_ space: SpaceInfo, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let limited = String(trimmed.prefix(60))
        if limited.isEmpty { names[space.uuid] = nil } else { names[space.uuid] = limited }
        defaults.set(names, forKey: Key.names)
        onChange()
    }

    /// The color you gave it. Nil for the default.
    public func color(for space: SpaceInfo) -> SpaceColor? { colors[space.uuid] }

    public func setColor(_ color: SpaceColor?, for space: SpaceInfo) {
        colors[space.uuid] = color
        saveColors()
    }

    private func saveColors() { defaults.set(colors.mapValues(\.rawValue), forKey: Key.colors) }

    /// Reads the Spaces again. With `announces`, as after macOS says you switched, it calls `onArrive`
    /// when the Space you're on isn't the one last announced, and returns it.
    @discardableResult
    public func refresh(announces: Bool = true) -> SpaceInfo? {
        let oldDisplays = displays, oldAvailable = isAvailable, oldCurrent = current
        guard let new = reader.read() else {
            isAvailable = false
            displays = []
            activeID = nil
            if oldAvailable || !oldDisplays.isEmpty { onChange() }
            return nil
        }
        isAvailable = true
        displays = new
        activeID = reader.activeSpaceID()
        let now = current
        var arrived: SpaceInfo?
        if announcedUUID == nil {
            // The first look isn't an arrival.
            announcedUUID = now?.uuid
        } else if announces, let now, now.uuid != announcedUUID {
            announcedUUID = now.uuid
            arrived = now
        }
        if let arrived { onArrive(arrived) }
        // Also when names shift, such as Desktop 2 becoming Desktop 3 after reordering.
        if new != oldDisplays || !oldAvailable || now != oldCurrent { onChange() }
        return arrived
    }

    /// Remembers the app for a full-screen Space, to name it when you haven't. Call once the app is in front.
    public func noteApp(_ name: String, for space: SpaceInfo) {
        guard space.isFullScreen, appNames[space.uuid] != name else { return }
        appNames[space.uuid] = name
        onChange()
    }

    /// Spaces that no longer exist keep their names and colors in storage, in case macOS brings them back,
    /// such as when a display is plugged in again. This removes those of Spaces not seen now.
    public func forgetMissing() {
        let present = Set(displays.flatMap(\.spaces).map(\.uuid))
        names = names.filter { present.contains($0.key) }
        defaults.set(names, forKey: Key.names)
        colors = colors.filter { present.contains($0.key) }
        saveColors()
    }
}
