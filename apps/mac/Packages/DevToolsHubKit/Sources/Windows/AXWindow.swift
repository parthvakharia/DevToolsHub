import AppKit
import ApplicationServices

/// A window in another app, controlled through the Accessibility permission.
///
/// Calls wait for the other app to answer, so run them off the main thread where possible.
public struct AXWindow: @unchecked Sendable { // AXUIElement is immutable and safe to use from any thread.
    struct Details {
        var title = ""
        var role: String?
        var subrole: String?
        var isMinimized = false
        /// The window its app would bring you back to.
        var isMain = false
        var isFullScreen = false
    }

    let element: AXUIElement

    /// Stops an app that isn't responding from holding us up for long. Applies to every call we make.
    static func limitWaiting() {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.25)
    }

    /// The app's windows on the current desktop plus minimized ones, or nil if it didn't answer.
    static func windows(of pid: pid_t) -> [AXWindow]? {
        var value: CFTypeRef?
        let app = AXUIElementCreateApplication(pid)
        switch AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) {
        case .success: return (value as? [AXUIElement] ?? []).map(AXWindow.init)
        case .noValue, .attributeUnsupported: return []
        default: return nil
        }
    }

    var id: CGWindowID? { PrivateAPI.windowID(of: element) }

    /// Nil once the window has closed.
    func details() -> Details? {
        let names = [
            kAXTitleAttribute, kAXRoleAttribute, kAXSubroleAttribute, kAXMinimizedAttribute, kAXMainAttribute, "AXFullScreen",
        ] as CFArray
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, names, [], &values) == .success,
              let values = values as? [Any], values.count == 6 else { return nil }
        // Some apps leave out one of these, but a window that's gone has neither.
        let role = values[1] as? String, subrole = values[2] as? String
        guard role != nil || subrole != nil else { return nil }
        return Details(
            title: values[0] as? String ?? "", role: role, subrole: subrole, isMinimized: values[3] as? Bool ?? false,
            isMain: values[4] as? Bool ?? false, isFullScreen: values[5] as? Bool ?? false)
    }

    /// Brings the window to the front, along with its app.
    func focus(pid: pid_t) {
        AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
        Self.activate(pid: pid)
        // Again, because activating can bring a different window of the same app forward.
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
    }

    static func activate(pid: pid_t) {
        let app = NSRunningApplication(processIdentifier: pid)
        if app?.isHidden == true { app?.unhide() }
        // macOS may ignore `activate` from an app that isn't in front, so ask through Accessibility as well.
        AXUIElementSetAttributeValue(
            AXUIElementCreateApplication(pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        app?.activate()
    }

    static let finder = "com.apple.finder"

    func setMinimized(_ isMinimized: Bool) {
        AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, isMinimized as CFBoolean)
    }

    func setFullScreen(_ isFullScreen: Bool) {
        AXUIElementSetAttributeValue(element, "AXFullScreen" as CFString, isFullScreen as CFBoolean)
    }

    /// Whether the window in use in an app is full screen. Waits for the app, so call it off the main thread.
    public static func isFullScreen(pid: pid_t) -> Bool { reach(pid) { focused(in: pid)?.isFullScreen ?? false } }

    /// Runs Accessibility calls to an app where they're safe.
    ///
    /// Calls to our own app aren't sent anywhere: they change our windows right on the calling thread, and
    /// macOS stops the app if that isn't the main one. The main thread must never wait for the caller.
    static func reach<T: Sendable>(_ pid: pid_t, _ calls: @Sendable () -> T) -> T {
        guard pid == ProcessInfo.processInfo.processIdentifier, !Thread.isMainThread else { return calls() }
        return DispatchQueue.main.sync(execute: calls)
    }

    /// Presses the window's close button, so the app can still ask about unsaved changes.
    func close() {
        var button: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXCloseButtonAttribute as CFString, &button) == .success,
              let button, CFGetTypeID(button) == AXUIElementGetTypeID() else { return }
        AXUIElementPerformAction(button as! AXUIElement, kAXPressAction as CFString)
    }
}

/// macOS functions that Apple doesn't document. Other window managers rely on them too. They're looked up
/// while running, so if Apple removes one the app still opens, with fewer windows in the list.
enum PrivateAPI {
    private typealias GetWindow = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    private typealias Connection = @convention(c) () -> Int32
    private typealias ActiveSpace = @convention(c) (Int32) -> UInt64
    private typealias WindowSpaces = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?

    private static let getWindow = find("_AXUIElementGetWindow", as: GetWindow.self)
    private static let connection = find("CGSMainConnectionID", as: Connection.self)
    private static let activeSpaceID = find("CGSGetActiveSpace", as: ActiveSpace.self)
    private static let windowSpaces = find("CGSCopySpacesForWindows", as: WindowSpaces.self)

    private static func find<T>(_ name: String, as type: T.Type) -> T? {
        let anyLibrary = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        return dlsym(anyLibrary, name).map { unsafeBitCast($0, to: type) }
    }

    static func windowID(of element: AXUIElement) -> CGWindowID? {
        var id: CGWindowID = 0
        guard let getWindow, getWindow(element, &id) == .success, id != 0 else { return nil }
        return id
    }

    static func activeSpace() -> UInt64? {
        guard let connection, let activeSpaceID else { return nil }
        return activeSpaceID(connection())
    }

    /// The desktops a window is on. Empty for closed windows, background tabs and apps' hidden helpers.
    static func spaces(of window: CGWindowID) -> Set<UInt64> {
        guard let connection, let windowSpaces else { return [] }
        let everySpace: Int32 = 7
        let spaces = windowSpaces(connection(), everySpace, [window] as CFArray)?.takeRetainedValue() as? [NSNumber]
        return Set((spaces ?? []).map(\.uint64Value))
    }
}
