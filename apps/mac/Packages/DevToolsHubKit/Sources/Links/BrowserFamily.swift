import Foundation

/// What looking for a browser's profiles found.
public enum ProfileSearch: Equatable, Sendable {
    case found([BrowserProfile])
    /// macOS refused. Since macOS 27 it keeps other apps out of the data of Chrome, Edge, Brave and
    /// Firefox. It doesn't ask the user, but adds a switch for the browser under the app's name in
    /// Files & Folders, turned off.
    case blocked
}

/// How a browser keeps profiles and takes command-line options.
public enum BrowserFamily: Equatable, Sendable {
    /// Chrome and browsers built on it. The value is its folder in Application Support.
    case chromium(String)
    /// Firefox and browsers built on it. The value is its folder in Application Support.
    case firefox(String)
    case other

    static let chromiumFolders: [String: String] = [
        "com.google.Chrome": "Google/Chrome",
        "com.google.Chrome.beta": "Google/Chrome Beta",
        "com.google.Chrome.dev": "Google/Chrome Dev",
        "com.google.Chrome.canary": "Google/Chrome Canary",
        "org.chromium.Chromium": "Chromium",
        "com.brave.Browser": "BraveSoftware/Brave-Browser",
        "com.brave.Browser.beta": "BraveSoftware/Brave-Browser-Beta",
        "com.brave.Browser.nightly": "BraveSoftware/Brave-Browser-Nightly",
        "com.microsoft.edgemac": "Microsoft Edge",
        "com.microsoft.edgemac.Beta": "Microsoft Edge Beta",
        "com.microsoft.edgemac.Dev": "Microsoft Edge Dev",
        "com.microsoft.edgemac.Canary": "Microsoft Edge Canary",
        "com.vivaldi.Vivaldi": "Vivaldi",
        "net.imput.helium": "net.imput.helium",
    ]

    static let firefoxFolders: [String: String] = [
        "org.mozilla.firefox": "Firefox",
        "org.mozilla.firefoxdeveloperedition": "Firefox",
        "org.mozilla.nightly": "Firefox",
        "app.zen-browser.zen": "zen",
        "org.mozilla.librewolf": "librewolf",
        "net.waterfox.waterfox": "Waterfox",
    ]

    public init(bundleID: String) {
        if let folder = Self.chromiumFolders[bundleID] {
            self = .chromium(folder)
        } else if let folder = Self.firefoxFolders[bundleID] {
            self = .firefox(folder)
        } else {
            self = .other
        }
    }

    public var supportsPrivateWindow: Bool { self != .other }

    /// Where the browser lists its profiles. Nil for browsers without profiles.
    public func profileList(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL? {
        let support = home.appending(path: "Library/Application Support", directoryHint: .isDirectory)
        return switch self {
        case .chromium(let folder): support.appending(path: folder).appending(path: "Local State")
        case .firefox(let folder): support.appending(path: folder).appending(path: "profiles.ini")
        case .other: nil
        }
    }

    /// Looks for profiles on disk, in the order the browser shows them.
    public func findProfiles(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> ProfileSearch {
        guard let file = profileList(home: home) else { return .found([]) }
        do {
            return .found(try readProfiles(from: file))
        } catch {
            // Otherwise it's usually a browser that hasn't been opened yet.
            return Self.isRefused(file) ? .blocked : .found([])
        }
    }

    /// Asks the system directly, since Foundation doesn't always give the same error for a refusal.
    private static func isRefused(_ file: URL) -> Bool {
        let descriptor = open(file.path(percentEncoded: false), O_RDONLY)
        guard descriptor < 0 else {
            close(descriptor)
            return false
        }
        return errno == EPERM || errno == EACCES
    }

    /// Reads the browser's own list of profiles.
    public func readProfiles(from file: URL) throws -> [BrowserProfile] {
        switch self {
        case .chromium: Self.chromiumProfiles(localState: try Data(contentsOf: file))
        case .firefox: Self.firefoxProfiles(ini: try String(contentsOf: file, encoding: .utf8))
        case .other: []
        }
    }

    static func chromiumProfiles(localState: Data) -> [BrowserProfile] {
        guard let json = try? JSONSerialization.jsonObject(with: localState) as? [String: Any],
              let profile = json["profile"] as? [String: Any],
              let cache = profile["info_cache"] as? [String: [String: Any]] else { return [] }
        let found = cache.map { folder, info in BrowserProfile(id: folder, name: info["name"] as? String ?? folder) }
        let order = profile["profiles_order"] as? [String] ?? []
        return found.sorted { a, b in
            let (i, j) = (order.firstIndex(of: a.id) ?? .max, order.firstIndex(of: b.id) ?? .max)
            return i != j ? i < j : a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    static func firefoxProfiles(ini: String) -> [BrowserProfile] {
        var names: [String] = []
        var inProfile = false
        for line in ini.components(separatedBy: .newlines) {
            let line = line.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                inProfile = line.hasPrefix("[Profile")
            } else if inProfile, line.hasPrefix("Name=") {
                names.append(String(line.dropFirst(5)))
            }
        }
        return names.map { BrowserProfile(id: $0, name: $0) }
    }

    /// Options to start the browser with, or nil to open the link the ordinary way.
    /// Only web and file links are passed, so the link can never be read as an option.
    public func launchArguments(for target: BrowserTarget, url: URL) -> [String]? {
        guard ["http", "https", "file"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        switch self {
        case .chromium:
            var arguments: [String] = []
            if let profile = target.profile { arguments.append("--profile-directory=\(profile.id)") }
            if target.privateWindow { arguments.append("--incognito") }
            return arguments.isEmpty ? nil : arguments + [url.absoluteString]
        case .firefox:
            var arguments: [String] = []
            if let profile = target.profile { arguments += ["-P", profile.id] }
            arguments += target.privateWindow ? ["--private-window", url.absoluteString] : ["--new-tab", url.absoluteString]
            return target.profile == nil && !target.privateWindow ? nil : arguments
        case .other:
            return nil
        }
    }
}
