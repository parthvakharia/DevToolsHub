import AppKit
import Links
import Observation

/// An app that can open web links.
struct InstalledBrowser: Identifiable, Hashable {
    let bundleID: String
    let name: String
    let url: URL
    let profiles: [BrowserProfile]
    /// macOS didn't let us read the profiles, so these are the ones the user added.
    var profilesAreBlocked = false
    var id: String { bundleID }
    /// One profile found on disk isn't a choice, but one the user added is there to be used.
    var offersProfiles: Bool { profiles.count > (profilesAreBlocked ? 0 : 1) }
    var family: BrowserFamily { BrowserFamily(bundleID: bundleID) }
}

/// One link that went through the router this session. Kept in memory only.
struct RecentLink: Identifiable {
    let id = UUID()
    let date = Date()
    let url: URL
    let changes: [String]
    let sourceName: String?
    let sourceBundleID: String?
    let target: BrowserTarget?
    let ruleName: String?
}

/// Becomes the default browser, then sends each link to the browser its rules pick.
@MainActor
@Observable
final class LinkController {
    static let fileURL = URL.applicationSupportDirectory.appending(path: "DevToolsHub/Links.json")
    static let ownID = Bundle.main.bundleIdentifier ?? ""
    private static let probe = URL(string: "https://example.com")!

    var settings: LinkSettings {
        didSet {
            guard settings != oldValue else { return }
            if !settings.keepsRecent { recent = [] }
            save()
        }
    }
    private(set) var browsers: [InstalledBrowser] = []
    private(set) var isDefaultBrowser = false
    private(set) var recent: [RecentLink] = []
    private(set) var errorMessage: String?

    @ObservationIgnored let router = LinkRouter()
    /// Shows the picker for a link. Set by the app delegate.
    @ObservationIgnored var presentPicker: (URL, LinkContext) -> Void = { _, _ in }
    @ObservationIgnored private var appInfoCache: [String: (name: String, icon: NSImage)?] = [:]

    init() {
        settings = LinkSettings.load(from: Self.fileURL) ?? LinkSettings()
        refresh()
    }

    // MARK: Default browser

    func refresh() {
        var seen = Set<String>()
        browsers = NSWorkspace.shared.urlsForApplications(toOpen: Self.probe).compactMap { url in
            guard let id = Bundle(url: url)?.bundleIdentifier, id != Self.ownID, seen.insert(id).inserted else { return nil }
            let name = Self.displayName(of: url)
            return switch BrowserFamily(bundleID: id).findProfiles() {
            case .found(let profiles): InstalledBrowser(bundleID: id, name: name, url: url, profiles: profiles)
            case .blocked:
                InstalledBrowser(bundleID: id, name: name, url: url, profiles: addedProfiles[id] ?? [], profilesAreBlocked: true)
            }
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let current = Self.defaultBrowserID
        isDefaultBrowser = current == Self.ownID
        if settings.fallback == nil {
            let id = current.flatMap { $0 == Self.ownID ? nil : $0 } ?? "com.apple.Safari"
            if browsers.contains(where: { $0.bundleID == id }) { settings.fallback = BrowserTarget(bundleID: id) }
        }
    }

    static var defaultBrowserID: String? {
        NSWorkspace.shared.urlForApplication(toOpen: probe).flatMap { Bundle(url: $0)?.bundleIdentifier }
    }

    /// macOS asks the user to confirm.
    func becomeDefaultBrowser() async {
        errorMessage = nil
        if let current = Self.defaultBrowserID, current != Self.ownID {
            settings.fallback = settings.fallback ?? BrowserTarget(bundleID: current)
        }
        await setDefault(Bundle.main.bundleURL)
    }

    /// Hands links back to the fallback browser.
    func stopBeingDefaultBrowser() async {
        errorMessage = nil
        guard let id = settings.fallback?.bundleID,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else {
            errorMessage = "Choose a browser for links that match no rule first."
            return
        }
        await setDefault(url)
    }

    private func setDefault(_ app: URL) async {
        do {
            for scheme in ["http", "https"] {
                // macOS often changes both after one prompt, so skip the second if it's done.
                let current = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "\(scheme)://example.com")!)
                if current?.standardizedFileURL == app.standardizedFileURL { continue }
                try await NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: scheme)
            }
        } catch {
            // Cancelling the macOS prompt also lands here, so only explain real failures.
            let code = (error as NSError).code
            if code != NSUserCancelledError, code != -128 { errorMessage = error.localizedDescription }
        }
        refresh()
    }

    // MARK: Profiles macOS keeps from us

    private static let addedProfilesKey = "links.addedProfiles"

    /// By browser. Only used while macOS blocks the browser's own list.
    private var addedProfiles: [String: [BrowserProfile]] {
        UserDefaults.standard.data(forKey: Self.addedProfilesKey)
            .flatMap { try? JSONDecoder().decode([String: [BrowserProfile]].self, from: $0) } ?? [:]
    }

    func setProfiles(_ profiles: [BrowserProfile], for browser: InstalledBrowser) {
        var all = addedProfiles
        all[browser.bundleID] = profiles
        if let data = try? JSONEncoder().encode(all) { UserDefaults.standard.set(data, forKey: Self.addedProfilesKey) }
        refresh()
    }

    // MARK: Routing

    /// Called for every link macOS sends us.
    func handle(_ url: URL, source: NSRunningApplication?, modifiers: LinkModifiers) {
        let context = LinkContext(sourceBundleID: source?.bundleIdentifier, sourceName: source?.localizedName,
                                  modifiers: modifiers)
        let decision = router.route(url, context: context, settings: settings)
        switch decision.action {
        case .open(let target):
            if open(decision.url, with: target) {
                remember(decision, context: context, target: target)
            } else {
                presentPicker(decision.url, context)
            }
        case .ask, nil:
            presentPicker(decision.url, context)
        }
    }

    /// For the picker, after the user chooses.
    func open(_ url: URL, with target: BrowserTarget, context: LinkContext, rememberHost: Bool) {
        if rememberHost, let host = url.host().flatMap(LinkCondition.normalizedDomainForRule) {
            settings.rules.insert(LinkRule(conditions: [LinkCondition(.domain, host)], action: .open(target)), at: 0)
        }
        guard open(url, with: target) else {
            NSSound.beep()
            return
        }
        remember(url, changes: [], context: context, target: target, ruleName: "Chosen in picker")
    }

    /// Returns false if the app is missing.
    @discardableResult
    func open(_ url: URL, with target: BrowserTarget) -> Bool {
        guard target.bundleID != Self.ownID,
              let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: target.bundleID) else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = !target.openInBackground
        if let arguments = BrowserFamily(bundleID: target.bundleID).launchArguments(for: target, url: url) {
            // A running browser only reads options from a new copy of itself, which passes the link
            // to the copy already open and quits.
            let isRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: target.bundleID).isEmpty
            configuration.createsNewApplicationInstance = isRunning
            configuration.arguments = arguments
            NSWorkspace.shared.openApplication(at: app, configuration: configuration) { [weak self] _, error in
                if let error { Task { @MainActor in self?.errorMessage = error.localizedDescription } }
            }
        } else {
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: configuration) { [weak self] _, error in
                if let error { Task { @MainActor in self?.errorMessage = error.localizedDescription } }
            }
        }
        return true
    }

    private func remember(_ decision: LinkDecision, context: LinkContext, target: BrowserTarget) {
        remember(decision.url, changes: decision.changes, context: context, target: target,
                 ruleName: decision.rule.map(displayName) ?? "No rule matched")
    }

    private func remember(_ url: URL, changes: [String], context: LinkContext, target: BrowserTarget, ruleName: String) {
        guard settings.keepsRecent else { return }
        recent.insert(RecentLink(url: url, changes: changes, sourceName: context.sourceName,
                                 sourceBundleID: context.sourceBundleID, target: target, ruleName: ruleName), at: 0)
        if recent.count > 50 { recent.removeLast(recent.count - 50) }
    }

    func clearRecent() { recent = [] }

    /// Reads what's typed in "Try a link". A missing scheme means https.
    static func parse(_ text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        let full = text.contains("://") ? text : "https://" + text
        guard let url = URL(string: full), url.host() != nil else { return nil }
        return url
    }

    // MARK: Names and icons

    func appInfo(_ bundleID: String) -> (name: String, icon: NSImage)? {
        if let cached = appInfoCache[bundleID] { return cached }
        let info = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map {
            (name: Self.displayName(of: $0), icon: NSWorkspace.shared.icon(forFile: $0.path))
        }
        appInfoCache[bundleID] = info
        return info
    }

    func title(of action: RuleAction?) -> String {
        switch action {
        case .open(let target): title(of: target)
        case .ask: "Ask each time"
        case nil: "Not chosen"
        }
    }

    func title(of target: BrowserTarget) -> String {
        var title = appInfo(target.bundleID)?.name ?? target.bundleID
        if let profile = target.profile { title += " · " + profile.name }
        if target.privateWindow { title += " · Private" }
        return title
    }

    func displayName(_ rule: LinkRule) -> String {
        if !rule.name.isEmpty { return rule.name }
        let parts = rule.conditions.map(\.summary).filter { !$0.isEmpty }
        return parts.isEmpty ? "New rule" : parts.joined(separator: rule.match == .all ? " and " : " or ")
    }

    static func displayName(of app: URL) -> String {
        FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
    }

    // MARK: Saving

    private func save() {
        do {
            try settings.save(to: Self.fileURL)
            if errorMessage?.hasPrefix("Couldn’t save") == true { errorMessage = nil }
        } catch {
            errorMessage = "Couldn’t save link rules: \(error.localizedDescription)"
        }
    }

    func export(to url: URL) throws { try settings.encoded().write(to: url, options: .atomic) }

    func importSettings(from url: URL) throws {
        let data = try Data(contentsOf: url)
        settings = try JSONDecoder().decode(LinkSettings.self, from: data)
    }
}

extension LinkCondition {
    /// The host as a domain for a new rule, without `www.`.
    static func normalizedDomainForRule(_ host: String) -> String? {
        LinkCondition(.domain, host).domains.first
    }
}
