import AppKit
import ApplicationServices
import Observation

public enum Permission: String, CaseIterable, Identifiable, Sendable {
    case accessibility
    case screenRecording

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .accessibility: "Accessibility"
        case .screenRecording: "Screen Recording"
        }
    }

    public var reason: String {
        switch self {
        case .accessibility: "Lets clipboard history paste for you, and lets window tools find, switch and move windows."
        case .screenRecording: "Shows window previews in the window switcher. Optional."
        }
    }

    public var symbol: String {
        switch self {
        case .accessibility: "accessibility"
        case .screenRecording: "rectangle.dashed.badge.record"
        }
    }

    /// What `tccutil` calls it.
    var serviceName: String {
        switch self {
        case .accessibility: "Accessibility"
        case .screenRecording: "ScreenCapture"
        }
    }

    var settingsURL: URL {
        let pane = self == .accessibility ? "Privacy_Accessibility" : "Privacy_ScreenCapture"
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!
    }
}

@MainActor
@Observable
public final class PermissionCenter {
    public private(set) var granted: Set<Permission> = []
    /// Permissions asked for since the app opened.
    public private(set) var requested: Set<Permission> = []
    /// Permissions that couldn't be reset.
    public private(set) var resetFailed: Set<Permission> = []
    /// Whether to show a reminder when the app opens with a permission missing.
    public var remindsAtLaunch: Bool {
        didSet { defaults.set(!remindsAtLaunch, forKey: Self.muteKey) }
    }

    /// What to remind people about when the app opens, given what the features they've turned on need.
    public func launchReminder(needed: Set<Permission>) -> [Permission] {
        guard remindsAtLaunch else { return [] }
        return Permission.allCases.filter { needed.contains($0) && !granted.contains($0) }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let isGranted: (Permission) -> Bool
    @ObservationIgnored private let clearEntry: (Permission) async -> Bool
    /// Quits the app and opens it again.
    @ObservationIgnored public var reopen: () -> Void = {}
    private static let muteKey = "mutePermissionReminder"
    private static let askKey = "askForPermissionAtLaunch"

    /// `isGranted` and `clearEntry` can be replaced in tests.
    public init(
        defaults: UserDefaults = .standard,
        isGranted: @escaping (Permission) -> Bool = PermissionCenter.systemStatus,
        clearEntry: @escaping (Permission) async -> Bool = PermissionCenter.clearSystemEntry
    ) {
        self.defaults = defaults
        self.isGranted = isGranted
        self.clearEntry = clearEntry
        remindsAtLaunch = !defaults.bool(forKey: Self.muteKey)
        refresh()
    }

    public nonisolated static func systemStatus(_ permission: Permission) -> Bool {
        switch permission {
        case .accessibility: AXIsProcessTrusted()
        case .screenRecording: CGPreflightScreenCaptureAccess()
        }
    }

    /// Only checks; never shows a prompt.
    public func refresh() {
        let current = Set(Permission.allCases.filter(isGranted))
        if current != granted { granted = current }
    }

    /// Shows the macOS prompt, which has its own button for opening System Settings.
    ///
    /// Don't open System Settings here as well: it can cover the prompt. macOS shows one permission
    /// prompt at a time, and while one is open it drops other requests, so a hidden prompt would
    /// keep the app out of the Screen Recording list.
    public func request(_ permission: Permission) {
        switch permission {
        case .accessibility:
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        case .screenRecording:
            _ = CGRequestScreenCaptureAccess()
        }
        requested.insert(permission)
        refresh()
    }

    /// For when a feature is turned on. Does nothing if the permission is already allowed.
    public func requestIfMissing(_ permission: Permission) {
        refresh()
        if !granted.contains(permission) { request(permission) }
    }

    /// For a permission that looks on but doesn't count. macOS ties it to the app's signature, so after
    /// replacing the app with a differently signed copy the old entry stays and blocks a new one.
    /// Removes the entry, then reopens the app, which asks again.
    public func reset(_ permission: Permission) async {
        guard await clearEntry(permission) else {
            resetFailed.insert(permission)
            return
        }
        defaults.set(permission.rawValue, forKey: Self.askKey)
        reopen()
    }

    /// The permission to ask for after a reset reopened the app. Given only once.
    public func takeRequestAfterReset() -> Permission? {
        let permission = defaults.string(forKey: Self.askKey).flatMap(Permission.init(rawValue:))
        defaults.removeObject(forKey: Self.askKey)
        return permission.flatMap { granted.contains($0) ? nil : $0 }
    }

    /// Only this app's own entry. Other apps keep theirs.
    public nonisolated static func clearSystemEntry(_ permission: Permission) async -> Bool {
        guard let app = Bundle.main.bundleIdentifier else { return false }
        return await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            process.arguments = ["reset", permission.serviceName, app]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus == 0) }
            do { try process.run() } catch { continuation.resume(returning: false) }
        }
    }

    /// For when macOS won't prompt again because it already asked once.
    public func openSettings(for permission: Permission) {
        NSWorkspace.shared.open(permission.settingsURL)
    }
}
