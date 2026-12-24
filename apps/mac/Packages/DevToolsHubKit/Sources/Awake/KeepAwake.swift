import Foundation
import Observation

/// How long to stay awake.
public enum AwakeLimit: Hashable, Sendable {
    case indefinitely
    case minutes(Int)
    case until(Date)
    /// Until this app quits.
    case whileRunning(bundleID: String, name: String)

    /// The choices offered in the menu and on the screen.
    public static let presets: [AwakeLimit] = [
        .minutes(15), .minutes(30), .minutes(60), .minutes(120), .minutes(240), .minutes(480), .indefinitely,
    ]

    public var title: String {
        switch self {
        case .indefinitely: return "Indefinitely"
        case .minutes(let minutes): return Self.duration(minutes)
        case .until(let date): return "Until \(date.formatted(date: .omitted, time: .shortened))"
        case .whileRunning(_, let name): return "While \(name) is open"
        }
    }

    static func duration(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) min" : minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }

    /// For saving the shortcut's choice. Only presets are saved.
    public var presetKey: String {
        switch self {
        case .minutes(let minutes): "\(minutes)"
        default: "indefinitely"
        }
    }

    public init(presetKey: String) {
        self = Int(presetKey).map(AwakeLimit.minutes) ?? .indefinitely
    }
}

/// A stretch of time the Mac is kept awake.
public struct AwakeSession: Hashable, Sendable {
    public var limit: AwakeLimit
    public var start: Date
    /// When it ends on its own, if it has a time limit.
    public var end: Date?

    public var duration: TimeInterval? { end.map { $0.timeIntervalSince(start) } }
}

/// Keeps the Mac awake for a while, then lets it sleep again.
@MainActor
@Observable
public final class KeepAwake {
    private enum Key {
        static let kind = "keepAwake.kind"
        static let batteryFloor = "keepAwake.batteryFloor"
        static let shortcutLimit = "keepAwake.shortcutLimit"
    }

    public private(set) var session: AwakeSession?
    /// Why the last session ended, such as "Battery fell to 20%". Cleared when a new one starts.
    public private(set) var lastEnding: String?
    public private(set) var problem: String?

    public var kind: AwakeKind {
        didSet {
            defaults.set(kind.rawValue, forKey: Key.kind)
            if session != nil { assert() }
        }
    }
    /// Stops when the battery falls to this percentage while not charging. Nil never stops.
    public var batteryFloor: Int? {
        didSet {
            defaults.set(batteryFloor ?? 0, forKey: Key.batteryFloor)
            check()
        }
    }
    /// What the global shortcut turns on.
    public var shortcutLimit: AwakeLimit {
        didSet { defaults.set(shortcutLimit.presetKey, forKey: Key.shortcutLimit) }
    }

    public var isOn: Bool { session != nil }
    @ObservationIgnored public var onChange: () -> Void = {}

    @ObservationIgnored private let power: PowerAsserting
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let battery: () -> BatteryState?
    @ObservationIgnored private let isRunning: (String) -> Bool
    @ObservationIgnored private var ticker: Task<Void, Never>?

    public init(
        power: PowerAsserting, defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init,
        battery: @escaping () -> BatteryState? = BatteryState.current, isRunning: @escaping (String) -> Bool
    ) {
        self.power = power
        self.defaults = defaults
        self.now = now
        self.battery = battery
        self.isRunning = isRunning
        kind = AwakeKind(rawValue: defaults.string(forKey: Key.kind) ?? "") ?? .display
        let floor = defaults.integer(forKey: Key.batteryFloor)
        batteryFloor = floor > 0 ? floor : nil
        shortcutLimit = AwakeLimit(presetKey: defaults.string(forKey: Key.shortcutLimit) ?? "indefinitely")
    }

    /// Starts, or replaces the current session.
    public func start(_ limit: AwakeLimit) {
        let start = now()
        let end: Date? = switch limit {
        case .minutes(let minutes): start.addingTimeInterval(TimeInterval(minutes * 60))
        case .until(let date): date
        case .indefinitely, .whileRunning: nil
        }
        if let end, end <= start {
            problem = "Choose a time in the future."
            return
        }
        if case .whileRunning(let id, let name) = limit, !isRunning(id) {
            problem = "\(name) isn’t open."
            return
        }
        problem = nil
        lastEnding = nil
        session = AwakeSession(limit: limit, start: start, end: end)
        guard assert() else { return }
        startTicking()
        check()
        onChange()
    }

    public func stop() { end(nil) }

    /// For the shortcut: turns off if on, otherwise starts the shortcut's choice.
    public func toggle() { isOn ? stop() : start(shortcutLimit) }

    /// Adds time to a timed session.
    public func extend(minutes: Int) {
        guard var session, let end = session.end else { return }
        session.end = max(end, now()).addingTimeInterval(TimeInterval(minutes * 60))
        if case .minutes = session.limit {
            session.limit = .minutes(Int((session.end!.timeIntervalSince(session.start) / 60).rounded()))
        } else {
            session.limit = .until(session.end!)
        }
        self.session = session
        onChange()
    }

    public var remaining: TimeInterval? {
        session?.end.map { max(0, $0.timeIntervalSince(now())) }
    }

    /// Ends the session when its time, app or battery says so. Runs every few seconds while on.
    public func check() {
        guard let session else { return }
        if let end = session.end, now() >= end {
            self.end("Ended after \(AwakeLimit.duration(Int((end.timeIntervalSince(session.start) / 60).rounded())))")
        } else if case .whileRunning(let id, let name) = session.limit, !isRunning(id) {
            self.end("Ended when \(name) quit")
        } else if let floor = batteryFloor, let state = battery(), !state.isCharging, state.percent <= floor {
            self.end("Ended when the battery fell to \(state.percent)%")
        }
    }

    @discardableResult
    private func assert() -> Bool {
        let reason = kind == .display ? "Keep Awake in DevTools Hub (display on)" : "Keep Awake in DevTools Hub"
        guard power.hold(kind, reason: reason) else {
            session = nil
            problem = "macOS didn’t allow staying awake."
            onChange()
            return false
        }
        return true
    }

    private func end(_ reason: String?) {
        guard session != nil else { return }
        power.release()
        session = nil
        lastEnding = reason
        ticker?.cancel()
        ticker = nil
        onChange()
    }

    private func startTicking() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            // A continuous clock keeps counting while the Mac sleeps, for example with the lid closed.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2), clock: .continuous)
                self?.check()
            }
        }
    }
}
