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
    private static let muteKey = "mutePermissionReminder"

    /// `isGranted` can be replaced in tests.
    public init(
        defaults: UserDefaults = .standard,
        isGranted: @escaping (Permission) -> Bool = PermissionCenter.systemStatus
    ) {
        self.defaults = defaults
        self.isGranted = isGranted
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

    /// For when macOS won't prompt again because it already asked once.
    public func openSettings(for permission: Permission) {
        NSWorkspace.shared.open(permission.settingsURL)
    }
}
