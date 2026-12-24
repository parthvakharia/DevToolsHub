import Foundation

/// A Chrome-style or Firefox profile. `id` is what the browser needs (a folder name such as
/// "Profile 1", or a Firefox profile name); `name` is what people see.
public struct BrowserProfile: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// Where a link opens.
public struct BrowserTarget: Codable, Hashable, Sendable {
    public var bundleID: String
    public var profile: BrowserProfile?
    public var openInBackground = false
    public var privateWindow = false

    public init(bundleID: String, profile: BrowserProfile? = nil, openInBackground: Bool = false, privateWindow: Bool = false) {
        self.bundleID = bundleID
        self.profile = profile
        self.openInBackground = openInBackground
        self.privateWindow = privateWindow
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bundleID = try c.decode(String.self, forKey: .bundleID)
        profile = try c.decodeIfPresent(BrowserProfile.self, forKey: .profile)
        openInBackground = try c.decodeIfPresent(Bool.self, forKey: .openInBackground) ?? false
        privateWindow = try c.decodeIfPresent(Bool.self, forKey: .privateWindow) ?? false
    }
}

/// Keys that can be held while clicking a link.
public struct LinkModifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let shift = LinkModifiers(rawValue: 1 << 0)
    public static let control = LinkModifiers(rawValue: 1 << 1)
    public static let option = LinkModifiers(rawValue: 1 << 2)
    public static let command = LinkModifiers(rawValue: 1 << 3)

    public static let each: [(LinkModifiers, symbol: String, name: String)] = [
        (.control, "⌃", "Control"), (.option, "⌥", "Option"), (.shift, "⇧", "Shift"), (.command, "⌘", "Command"),
    ]

    public var symbols: String { Self.each.filter { contains($0.0) }.map(\.symbol).joined() }
    public var names: String { Self.each.filter { contains($0.0) }.map(\.name).joined(separator: "-") }
}

/// One test a link must pass.
public struct LinkCondition: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        /// One or more domains. Subdomains match too.
        case domain
        case contains
        case startsWith
        /// `*` stands for any text, as in `github.com/my-org/*`.
        case wildcard
        case regex
        /// The bundle ID of the app the link was clicked in.
        case sourceApp
        /// Keys held while clicking, stored as `LinkModifiers.rawValue`.
        case modifiers
        /// A JavaScript expression that returns true or false.
        case script

        public var title: String {
            switch self {
            case .domain: "Domain is"
            case .contains: "Link contains"
            case .startsWith: "Link starts with"
            case .wildcard: "Link matches pattern"
            case .regex: "Link matches regex"
            case .sourceApp: "Clicked in app"
            case .modifiers: "Keys held"
            case .script: "JavaScript returns true"
            }
        }
    }

    public var id = UUID()
    public var kind: Kind
    public var value: String

    public init(_ kind: Kind, _ value: String) {
        self.kind = kind
        self.value = value
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        kind = try c.decode(Kind.self, forKey: .kind)
        value = try c.decodeIfPresent(String.self, forKey: .value) ?? ""
    }
}

public enum RuleAction: Codable, Hashable, Sendable {
    case open(BrowserTarget)
    /// Shows the browser picker.
    case ask
}

public struct LinkRule: Codable, Hashable, Sendable, Identifiable {
    public enum Match: String, Codable, Sendable { case any, all }

    public var id = UUID()
    public var name = ""
    public var isEnabled = true
    public var match = Match.any
    public var conditions: [LinkCondition]
    public var action: RuleAction

    public init(name: String = "", match: Match = .any, conditions: [LinkCondition], action: RuleAction) {
        self.name = name
        self.match = match
        self.conditions = conditions
        self.action = action
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        match = try c.decodeIfPresent(Match.self, forKey: .match) ?? .any
        conditions = try c.decodeIfPresent([LinkCondition].self, forKey: .conditions) ?? []
        action = try c.decode(RuleAction.self, forKey: .action)
    }
}

/// Changes a link before rules see it.
public struct RewriteRule: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        /// Swaps one domain for another and keeps the rest of the link.
        case domain
        /// Replaces regex matches in the whole link. `$1` and so on insert groups.
        case regex

        public var title: String {
            switch self {
            case .domain: "Replace domain"
            case .regex: "Replace regex"
            }
        }
    }

    public var id = UUID()
    public var isEnabled = true
    public var kind: Kind
    public var find: String
    public var replace: String

    public init(kind: Kind, find: String, replace: String) {
        self.kind = kind
        self.find = find
        self.replace = replace
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        kind = try c.decode(Kind.self, forKey: .kind)
        find = try c.decodeIfPresent(String.self, forKey: .find) ?? ""
        replace = try c.decodeIfPresent(String.self, forKey: .replace) ?? ""
    }
}

/// Everything the user sets up. Saved as JSON, and readable by later versions of the app.
public struct LinkSettings: Codable, Hashable, Sendable {
    /// Where links go when no rule matches.
    public var fallback: BrowserTarget?
    public var rules: [LinkRule] = []
    public var rewrites: [RewriteRule] = []
    public var removesTracking = true
    public var unwrapsRedirects = true
    public var upgradesToHTTPS = false
    /// Holding these while clicking a link shows the picker. Empty turns it off.
    public var askModifiers = LinkModifiers.option
    /// Keeps a list of recent links in memory, so rules can be made from them.
    public var keepsRecent = true

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = LinkSettings()
        fallback = try c.decodeIfPresent(BrowserTarget.self, forKey: .fallback)
        rules = try c.decodeIfPresent([LinkRule].self, forKey: .rules) ?? d.rules
        rewrites = try c.decodeIfPresent([RewriteRule].self, forKey: .rewrites) ?? d.rewrites
        removesTracking = try c.decodeIfPresent(Bool.self, forKey: .removesTracking) ?? d.removesTracking
        unwrapsRedirects = try c.decodeIfPresent(Bool.self, forKey: .unwrapsRedirects) ?? d.unwrapsRedirects
        upgradesToHTTPS = try c.decodeIfPresent(Bool.self, forKey: .upgradesToHTTPS) ?? d.upgradesToHTTPS
        askModifiers = try c.decodeIfPresent(LinkModifiers.self, forKey: .askModifiers) ?? d.askModifiers
        keepsRecent = try c.decodeIfPresent(Bool.self, forKey: .keepsRecent) ?? d.keepsRecent
    }

    public static func load(from url: URL) -> LinkSettings? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(LinkSettings.self, from: data)
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoded().write(to: url, options: .atomic)
    }
}
