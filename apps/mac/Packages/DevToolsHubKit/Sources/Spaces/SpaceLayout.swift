import ColorSync
import CoreGraphics
import Foundation

/// One desktop or full-screen app in Mission Control.
public struct SpaceInfo: Equatable, Hashable, Sendable, Identifiable {
    /// macOS's ID for the Space. It stays the same after a restart, and when the Space is dragged to another display.
    public let uuid: String
    public let managedID: Int
    /// The display it is on now.
    public let displayID: String
    /// Its number in Mission Control, which counts on from one display to the next. Nil for full-screen apps.
    public let number: Int?
    public var isFullScreen: Bool { number == nil }
    public var id: String { uuid }

    public init(uuid: String, managedID: Int, displayID: String, number: Int?) {
        self.uuid = uuid
        self.managedID = managedID
        self.displayID = displayID
        self.number = number
    }
}

/// The Spaces on one display, in Mission Control's order.
public struct DisplaySpaces: Equatable, Sendable, Identifiable {
    public let displayID: String
    public let spaces: [SpaceInfo]
    /// The Space showing on this display now.
    public let currentUUID: String?
    public var id: String { displayID }

    public var current: SpaceInfo? { spaces.first { $0.uuid == currentUUID } }
}

public enum SpaceLayout {
    /// Reads what `CGSCopyManagedDisplaySpaces` returns. Entries it doesn't understand are skipped,
    /// so a change in a future macOS shows fewer Spaces rather than wrong ones.
    /// Desktops are numbered from the main display on.
    public static func parse(_ raw: [[String: Any]], mainDisplay: String? = nil) -> [DisplaySpaces] {
        let isMain: ([String: Any]) -> Bool = { mainDisplay != nil && $0["Display Identifier"] as? String == mainDisplay }
        var desktopNumber = 0
        return (raw.filter(isMain) + raw.filter { !isMain($0) }).compactMap { display in
            guard let displayID = display["Display Identifier"] as? String else { return nil }
            let spaces: [SpaceInfo] = ((display["Spaces"] as? [[String: Any]]) ?? []).compactMap { space in
                guard let uuid = space["uuid"] as? String, let managedID = space["ManagedSpaceID"] as? Int else { return nil }
                // Type 0 is a desktop; 4 is an app in full screen.
                let type = space["type"] as? Int ?? 0
                var number: Int?
                if type == 0 {
                    desktopNumber += 1
                    number = desktopNumber
                }
                // The first desktop can have an empty uuid on some versions; use its ID so it can still be named.
                return SpaceInfo(uuid: uuid.isEmpty ? "id-\(managedID)" : uuid, managedID: managedID,
                                 displayID: displayID, number: number)
            }
            let currentRaw = (display["Current Space"] as? [String: Any])
            let currentUUID = (currentRaw?["uuid"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? (currentRaw?["ManagedSpaceID"] as? Int).flatMap { id in spaces.first { $0.managedID == id }?.uuid }
            return DisplaySpaces(displayID: displayID, spaces: spaces, currentUUID: currentUUID)
        }
    }
}

/// Reads the Spaces from macOS.
@MainActor
public protocol SpaceReading {
    /// Nil when macOS doesn't give the list, so the feature can turn itself off.
    func read() -> [DisplaySpaces]?
    /// The ManagedSpaceID of the Space you're on: on the display you're using, as macOS decides.
    func activeSpaceID() -> Int?
}

/// Uses the window server's own list. macOS has no public API for Spaces, so the function is looked up
/// when needed: if a future macOS removes it, this returns nil instead of crashing.
@MainActor
public struct SystemSpaceReader: SpaceReading {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias CopySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private typealias ActiveSpace = @convention(c) (Int32) -> UInt64

    private static let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY)

    private static let functions: (MainConnection, CopySpaces)? = {
        guard let handle, let connection = dlsym(handle, "CGSMainConnectionID"),
              let copy = dlsym(handle, "CGSCopyManagedDisplaySpaces") else { return nil }
        return (unsafeBitCast(connection, to: MainConnection.self), unsafeBitCast(copy, to: CopySpaces.self))
    }()

    private static let active: ActiveSpace? = {
        guard let handle, let function = dlsym(handle, "CGSGetActiveSpace") else { return nil }
        return unsafeBitCast(function, to: ActiveSpace.self)
    }()

    public func activeSpaceID() -> Int? {
        guard let (connection, _) = Self.functions, let active = Self.active else { return nil }
        let id = active(connection())
        return id == 0 || id > UInt64(Int.max) ? nil : Int(id)
    }

    public init() {}

    public func read() -> [DisplaySpaces]? {
        guard let (connection, copy) = Self.functions,
              let raw = copy(connection())?.takeRetainedValue() as? [[String: Any]] else { return nil }
        return SpaceLayout.parse(raw, mainDisplay: Self.uuid(ofDisplay: CGMainDisplayID()))
    }

    /// The UUID macOS uses for a display, to match it with an NSScreen.
    public static func uuid(ofDisplay id: CGDirectDisplayID) -> String? {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String?
    }
}
