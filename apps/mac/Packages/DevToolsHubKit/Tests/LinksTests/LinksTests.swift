import Foundation
import Testing
@testable import Links

private func url(_ text: String) -> URL { URL(string: text)! }
private let chrome = BrowserTarget(bundleID: "com.google.Chrome")
private let firefox = BrowserTarget(bundleID: "org.mozilla.firefox")
private let safari = BrowserTarget(bundleID: "com.apple.Safari")

@Suite struct ConditionTests {
    let script = LinkScript()

    func check(_ kind: LinkCondition.Kind, _ value: String, _ link: String, _ context: LinkContext = .init()) -> Bool {
        LinkCondition(kind, value).matches(url(link), context, script: script)
    }

    @Test func domainsIncludeSubdomainsButNotLookalikes() {
        #expect(check(.domain, "github.com", "https://github.com/x"))
        #expect(check(.domain, "github.com", "https://gist.github.com/x"))
        #expect(check(.domain, "https://www.GitHub.com/some/path", "https://api.github.com"))
        #expect(!check(.domain, "github.com", "https://notgithub.com"))
        #expect(!check(.domain, "github.com", "https://github.com.evil.io"))
        #expect(check(.domain, "gitlab.com, github.com", "https://github.com"))
        #expect(check(.domain, "*.example.org", "https://a.example.org"))
    }

    @Test func wildcardsIgnoreSchemeAndWWW() {
        #expect(check(.wildcard, "github.com/acme/*", "https://www.github.com/acme/repo"))
        #expect(!check(.wildcard, "github.com/acme/*", "https://github.com/other/repo"))
        #expect(check(.wildcard, "*.atlassian.net/*", "https://acme.atlassian.net/browse/X-1"))
        #expect(check(.wildcard, "http://*", "http://example.com/"))
        #expect(!check(.wildcard, "http://*", "https://example.com/"))
    }

    @Test func textRegexAppsAndKeys() {
        #expect(check(.contains, "ZOOM.us/j/", "https://acme.zoom.us/j/123"))
        #expect(check(.startsWith, "docs.google.com/spreadsheets", "https://docs.google.com/spreadsheets/d/1"))
        #expect(check(.regex, #"\.(dev|test)\.acme\.com"#, "https://api.dev.acme.com/"))
        #expect(!check(.regex, "([", "https://example.com"))
        let slack = LinkContext(sourceBundleID: "com.tinyspeck.slackmacgap", modifiers: [.shift, .option])
        #expect(check(.sourceApp, "com.tinyspeck.slackmacgap", "https://a.com", slack))
        #expect(!check(.sourceApp, "com.apple.mail", "https://a.com", slack))
        #expect(check(.modifiers, String(LinkModifiers.shift.rawValue), "https://a.com", slack))
        #expect(!check(.modifiers, String(LinkModifiers.command.rawValue), "https://a.com", slack))
    }

    @Test func scripts() {
        let context = LinkContext(sourceBundleID: "com.apple.mail", sourceName: "Mail", modifiers: [.shift])
        #expect(check(.script, #"url.hostname.endsWith(".dev")"#, "https://my.app.dev/"))
        #expect(check(.script, "url.params.tab === 'issues'", "https://a.com/?tab=issues"))
        #expect(check(.script, "app && app.bundleId == 'com.apple.mail' && keys.shift", "https://a.com", context))
        #expect(check(.script, "if (url.pathname.length > 3) { return true }\nreturn false", "https://a.com/long"))
        #expect(!check(.script, "throw new Error('x')", "https://a.com"))
        #expect(LinkCondition(.script, "url.host ===").problem != nil)
        #expect(LinkCondition(.script, "url.host === 'a.com'").problem == nil)
    }

    @Test func endlessScriptsStop() {
        #expect(!check(.script, "while (true) {}", "https://a.com"))
    }
}

@Suite struct CleanerTests {
    @Test func removesTrackingAndKeepsTheRest() {
        var settings = LinkSettings()
        settings.unwrapsRedirects = false
        let (cleaned, changes) = LinkCleaner.clean(
            url("https://example.com/a?id=7&utm_source=x&utm_medium=y&fbclid=z&q=a%20b#top"), settings: settings)
        #expect(cleaned.absoluteString == "https://example.com/a?id=7&q=a%20b#top")
        #expect(changes.count == 1)
        #expect(LinkCleaner.clean(url("https://example.com/?si=1"), settings: settings).url.absoluteString
            == "https://example.com/?si=1")
        #expect(LinkCleaner.clean(url("https://youtu.be/abc?si=1"), settings: settings).url.absoluteString
            == "https://youtu.be/abc")
    }

    @Test func unwrapsNestedRedirects() {
        let inner = "https://github.com/a?b=1&c=2"
        let google = "https://www.google.com/url?q=" + inner.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        let outlook = "https://eur01.safelinks.protection.outlook.com/?url="
            + google.addingPercentEncoding(withAllowedCharacters: .alphanumerics)! + "&data=x"
        let (cleaned, changes) = LinkCleaner.clean(url(outlook), settings: LinkSettings())
        #expect(cleaned.absoluteString == inner)
        #expect(changes.count == 2)
        // Never unwraps into something that isn't a web link.
        #expect(LinkCleaner.unwrap(url("https://www.google.com/url?q=javascript:alert(1)")) == nil)
    }

    @Test func rewritesAndHTTPS() {
        var settings = LinkSettings()
        settings.upgradesToHTTPS = true
        settings.rewrites = [
            RewriteRule(kind: .domain, find: "x.com", replace: "xcancel.com"),
            RewriteRule(kind: .regex, find: #"^https://old\.acme\.com/(.*)$"#, replace: "https://new.acme.com/$1"),
            RewriteRule(kind: .regex, find: "^https://.*$", replace: "javascript:alert(1)"),
        ]
        #expect(LinkCleaner.clean(url("http://www.x.com/user/status/1"), settings: settings).url.absoluteString
            == "https://xcancel.com/user/status/1")
        #expect(LinkCleaner.clean(url("https://old.acme.com/p?q=1"), settings: settings).url.absoluteString
            == "https://new.acme.com/p?q=1")
        #expect(LinkCleaner.clean(url("http://localhost:3000/"), settings: settings).url.absoluteString
            == "http://localhost:3000/")
    }
}

@Suite struct RouterTests {
    let router = LinkRouter()

    @Test func firstEnabledMatchWinsElseFallback() {
        var settings = LinkSettings()
        settings.fallback = safari
        var disabled = LinkRule(conditions: [LinkCondition(.domain, "github.com")], action: .open(firefox))
        disabled.isEnabled = false
        settings.rules = [
            disabled,
            LinkRule(name: "Work", conditions: [LinkCondition(.domain, "github.com")], action: .open(chrome)),
            LinkRule(conditions: [LinkCondition(.domain, "github.com")], action: .open(firefox)),
        ]
        let decision = router.route(url("https://github.com/?utm_source=a"), context: .init(), settings: settings)
        #expect(decision.rule?.name == "Work")
        #expect(decision.action == .open(chrome))
        #expect(decision.url.absoluteString == "https://github.com/")
        let other = router.route(url("https://apple.com"), context: .init(), settings: settings)
        #expect(other.reason == .fallback)
        #expect(other.action == .open(safari))
    }

    @Test func allMatchesNeedEveryCondition() {
        var settings = LinkSettings()
        settings.rules = [LinkRule(match: .all, conditions: [
            LinkCondition(.domain, "zoom.us"), LinkCondition(.sourceApp, "com.tinyspeck.slackmacgap"),
        ], action: .open(chrome))]
        #expect(router.route(url("https://zoom.us/j/1"), context: .init(), settings: settings).rule == nil)
        let slack = LinkContext(sourceBundleID: "com.tinyspeck.slackmacgap")
        #expect(router.route(url("https://zoom.us/j/1"), context: slack, settings: settings).rule != nil)
    }

    @Test func askKeysComeFirst() {
        var settings = LinkSettings()
        settings.rules = [LinkRule(conditions: [LinkCondition(.domain, "a.com")], action: .open(chrome))]
        let decision = router.route(url("https://a.com"), context: .init(modifiers: [.option]), settings: settings)
        #expect(decision.action == .ask)
        settings.askModifiers = []
        #expect(router.route(url("https://a.com"), context: .init(modifiers: [.option]), settings: settings).rule != nil)
    }

    @Test func settingsSurviveSavingAndOlderFiles() throws {
        var settings = LinkSettings()
        settings.fallback = BrowserTarget(bundleID: "com.google.Chrome", profile: .init(id: "Profile 1", name: "Work"))
        settings.rules = [LinkRule(conditions: [LinkCondition(.regex, "a")], action: .ask)]
        let decoded = try JSONDecoder().decode(LinkSettings.self, from: settings.encoded())
        #expect(decoded == settings)
        let handWritten = #"{"rules":[{"conditions":[{"kind":"domain","value":"a.com"}],"action":{"open":{"_0":{"bundleID":"x"}}}}]}"#
        let minimal = try JSONDecoder().decode(LinkSettings.self, from: Data(handWritten.utf8))
        #expect(minimal.rules.first?.isEnabled == true)
        #expect(minimal.removesTracking)
    }
}

@Suite struct BrowserTests {
    @Test func readsChromiumProfilesInOrder() {
        let json = #"{"profile":{"info_cache":{"Default":{"name":"Personal"},"Profile 2":{"name":"Work"}},"profiles_order":["Profile 2","Default"]}}"#
        #expect(BrowserFamily.chromiumProfiles(localState: Data(json.utf8)).map(\.name) == ["Work", "Personal"])
    }

    @Test func readsFirefoxProfiles() {
        let ini = "[Install123]\nDefault=x\n\n[Profile1]\nName=work\nPath=a\n\n[Profile0]\nName=default-release\n"
        #expect(BrowserFamily.firefoxProfiles(ini: ini).map(\.id) == ["work", "default-release"])
    }

    @Test func tellsBlockedProfilesFromMissingOnes() throws {
        let files = FileManager.default
        let home = files.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? files.removeItem(at: home) }
        let family = BrowserFamily(bundleID: "com.google.Chrome")
        #expect(family.findProfiles(home: home) == .found([]))

        let file = try #require(family.profileList(home: home))
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"profile":{"info_cache":{"Default":{"name":"Personal"}}}}"#.utf8).write(to: file)
        #expect(family.findProfiles(home: home) == .found([.init(id: "Default", name: "Personal")]))

        try files.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        #expect(family.findProfiles(home: home) == .blocked)
        #expect(BrowserFamily(bundleID: "com.apple.Safari").findProfiles(home: home) == .found([]))
    }

    @Test func launchArguments() {
        let link = url("https://a.com/")
        let work = BrowserTarget(bundleID: "com.google.Chrome", profile: .init(id: "Profile 1", name: "Work"))
        #expect(BrowserFamily(bundleID: work.bundleID).launchArguments(for: work, url: link)
            == ["--profile-directory=Profile 1", "https://a.com/"])
        #expect(BrowserFamily(bundleID: "com.google.Chrome").launchArguments(for: chrome, url: link) == nil)
        let ffPrivate = BrowserTarget(bundleID: "org.mozilla.firefox", privateWindow: true)
        #expect(BrowserFamily(bundleID: "org.mozilla.firefox").launchArguments(for: ffPrivate, url: link)
            == ["--private-window", "https://a.com/"])
        #expect(BrowserFamily(bundleID: "com.apple.Safari").launchArguments(for: safari, url: link) == nil)
        #expect(BrowserFamily(bundleID: work.bundleID).launchArguments(for: work, url: url("mailto:a@b.c")) == nil)
    }
}
