import Foundation

/// Which windows a shortcut lists.
public enum SwitcherScope: String, CaseIterable, Sendable { case all, app, desktop, display }

public enum SwitcherStyle: String, CaseIterable, Sendable { case previews, icons, titles }

public enum SwitcherSize: String, CaseIterable, Sendable { case automatic, small, medium, large }

public enum SwitcherOrder: String, CaseIterable, Sendable { case recent, app, title }

/// What happens when the shortcut's keys are let go.
public enum SwitcherRelease: String, CaseIterable, Sendable { case switchWindow, stayOpen, search }

/// Something to do to the selected window without switching to it.
public enum WindowCommand: CaseIterable, Sendable { case close, minimize, fullScreen, hide, quit }

/// An app the switcher treats differently.
public struct SwitcherException: Codable, Identifiable, Equatable, Sendable {
    /// When the switcher's shortcuts are left to the app. Useful for remote desktops and virtual machines.
    public enum Pause: String, Codable, CaseIterable, Sendable { case never, fullScreen, always }

    public var id: String { bundleID }
    public let bundleID: String
    public let name: String
    public var isHidden: Bool
    public var pause: Pause

    public init(bundleID: String, name: String, isHidden: Bool = true, pause: Pause = .never) {
        self.bundleID = bundleID
        self.name = name
        self.isHidden = isHidden
        self.pause = pause
    }
}
