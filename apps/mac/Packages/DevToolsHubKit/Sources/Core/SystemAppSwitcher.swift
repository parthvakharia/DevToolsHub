import Darwin
import Foundation

/// Turns off macOS's own ⌘Tab while one of our shortcuts uses it, and gives it back afterwards.
///
/// macOS has no public way to do this, so the functions are looked up when needed: if a future macOS
/// removes them, ⌘Tab is refused as a shortcut and nothing else changes. The setting can outlive the
/// app, so it's also given back when the app is stopped or crashes, and at the next launch if even
/// that wasn't possible.
@MainActor
public final class SystemAppSwitcher {
    /// macOS's numbers for ⌘Tab and ⇧⌘Tab.
    public nonisolated static let keys: [Int32] = [1, 2]

    public struct System {
        public var isEnabled: (Int32) -> Bool
        public var setEnabled: (Int32, Bool) -> Void

        public init(isEnabled: @escaping (Int32) -> Bool, setEnabled: @escaping (Int32, Bool) -> Void) {
            self.isEnabled = isEnabled
            self.setEnabled = setEnabled
        }
    }

    private static let takenKey = "hotkeys.takenFromSystem"
    private let system: System?
    private let defaults: UserDefaults
    /// Only what we turned off. Another switcher may have turned off the rest, and still need it off.
    private var taken: [Int32] = []

    public var isAvailable: Bool { system != nil }

    /// `system` can be replaced in tests.
    public init(system: System? = SystemAppSwitcher.macOS, defaults: UserDefaults = .standard) {
        self.system = system
        self.defaults = defaults
        // Left over from a time the app was stopped without a chance to give them back.
        taken = (defaults.array(forKey: Self.takenKey) as? [Int] ?? []).map(Int32.init).filter(Self.keys.contains)
        giveBack()
    }

    /// Safe to call again, such as after another app turned them back on.
    public func take() {
        guard let system else { return }
        let on = Self.keys.filter(system.isEnabled)
        guard !on.isEmpty else { return }
        taken = Self.keys.filter { taken.contains($0) || on.contains($0) }
        defaults.set(taken.map(Int.init), forKey: Self.takenKey) // First, in case we're stopped in between.
        ExitGuard.keys = (taken.contains(1), taken.contains(2))
        ExitGuard.install()
        for key in on { system.setEnabled(key, false) }
    }

    public func giveBack() {
        guard let system, !taken.isEmpty else { return }
        for key in taken { system.setEnabled(key, true) }
        taken = []
        ExitGuard.keys = (false, false)
        defaults.removeObject(forKey: Self.takenKey)
    }

    fileprivate typealias SetEnabled = @convention(c) (Int32, Bool) -> Int32
    private typealias IsEnabled = @convention(c) (Int32) -> Bool

    public static let macOS: System? = {
        guard let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY),
              let set = dlsym(handle, "CGSSetSymbolicHotKeyEnabled"),
              let get = dlsym(handle, "CGSIsSymbolicHotKeyEnabled") else { return nil }
        let setEnabled = unsafeBitCast(set, to: SetEnabled.self), isEnabled = unsafeBitCast(get, to: IsEnabled.self)
        ExitGuard.setEnabled = setEnabled
        return System(isEnabled: { isEnabled($0) }, setEnabled: { _ = setEnabled($0, $1) })
    }()
}

/// Gives the keys back when the app is stopped from outside or crashes. Signal handlers can't use
/// objects, so this keeps plain values.
private enum ExitGuard {
    nonisolated(unsafe) static var setEnabled: SystemAppSwitcher.SetEnabled?
    nonisolated(unsafe) static var keys = (false, false)
    nonisolated(unsafe) private static var isInstalled = false
    nonisolated(unsafe) private static var sources: [any DispatchSourceSignal] = []

    static func giveBack() {
        if keys.0 { _ = setEnabled?(1, true) }
        if keys.1 { _ = setEnabled?(2, true) }
    }

    static func install() {
        guard !isInstalled else { return }
        isInstalled = true
        // Being asked to stop can wait for a queue, which is safer than interrupting whatever is running.
        for stop in [SIGTERM, SIGINT, SIGHUP] {
            signal(stop, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: stop, queue: .global(qos: .userInitiated))
            source.setEventHandler {
                giveBack()
                signal(stop, SIG_DFL)
                kill(getpid(), stop)
            }
            source.resume()
            sources.append(source)
        }
        // A crash can't wait. Returning runs the failed instruction again, now without this handler, so the
        // crash report shows the thread and place it really happened.
        for crash in [SIGABRT, SIGILL, SIGTRAP, SIGSEGV, SIGBUS, SIGFPE] {
            signal(crash) { crash in
                ExitGuard.giveBack()
                signal(crash, SIG_DFL)
            }
        }
    }
}
