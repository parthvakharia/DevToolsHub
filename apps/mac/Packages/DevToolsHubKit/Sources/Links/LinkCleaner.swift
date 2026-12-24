import Foundation

/// Changes made to a link before it's routed, applied in this order:
/// unwrap redirects, remove tracking, custom rewrites, upgrade to HTTPS.
public enum LinkCleaner {
    /// Query parameters that only exist to track clicks.
    static let trackingParameters: Set<String> = [
        "fbclid", "gclid", "gclsrc", "dclid", "gbraid", "wbraid", "msclkid", "yclid", "twclid", "ttclid", "li_fat_id",
        "mc_cid", "mc_eid", "_hsenc", "_hsmi", "__hssc", "__hstc", "__hsfp", "hsctatracking", "mkt_tok", "igshid",
        "oly_anon_id", "oly_enc_id", "vero_id", "vero_conv", "_openstat", "rb_clickid", "s_cid", "wickedid", "srsltid",
    ]
    /// Removed only on these sites, because elsewhere the same names can mean something.
    static let siteTrackingParameters: [String: Set<String>] = [
        "youtube.com": ["si", "feature", "pp"], "youtu.be": ["si", "feature"],
        "spotify.com": ["si", "context"], "instagram.com": ["igsh"], "x.com": ["s", "t", "ref_src"],
        "twitter.com": ["s", "t", "ref_src"], "amazon.com": ["ref_", "pd_rd_w", "pd_rd_r", "pf_rd_p", "pf_rd_r", "pd_rd_wg"],
    ]

    /// Sites that wrap a link in their own, with the real link in a query parameter.
    static let redirectors: [(host: String, path: String?, parameters: [String])] = [
        ("safelinks.protection.outlook.com", nil, ["url"]),
        ("google.com", "/url", ["q", "url"]),
        ("slack-redir.net", "/link", ["url"]),
        ("l.facebook.com", "/l.php", ["u"]),
        ("lm.facebook.com", "/l.php", ["u"]),
        ("l.instagram.com", nil, ["u"]),
        ("l.messenger.com", "/l.php", ["u"]),
        ("linkedin.com", "/redir/redirect", ["url"]),
        ("youtube.com", "/redirect", ["q"]),
        ("t.umblr.com", "/redirect", ["z"]),
        ("steamcommunity.com", "/linkfilter/", ["url", "u"]),
        ("out.reddit.com", nil, ["url"]),
    ]

    public static func clean(_ url: URL, settings: LinkSettings) -> (url: URL, changes: [String]) {
        var url = url
        var changes: [String] = []
        if settings.unwrapsRedirects {
            // Wrapped more than once happens, for example Outlook around Google.
            for _ in 0..<5 {
                guard let inner = unwrap(url) else { break }
                changes.append("Unwrapped a redirect from \(url.host() ?? "a site")")
                url = inner
            }
        }
        if settings.removesTracking, let (cleaned, removed) = removeTracking(url) {
            url = cleaned
            changes.append("Removed " + removed.joined(separator: ", "))
        }
        for rewrite in settings.rewrites where rewrite.isEnabled {
            if let changed = apply(rewrite, to: url), changed != url {
                changes.append(rewrite.kind == .domain
                    ? "Replaced \(rewrite.find) with \(rewrite.replace)" : "Rewrote with /\(rewrite.find)/")
                url = changed
            }
        }
        if settings.upgradesToHTTPS, url.scheme?.lowercased() == "http",
           var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
           !isLocal(url.host() ?? "") {
            parts.scheme = "https"
            if let upgraded = parts.url {
                url = upgraded
                changes.append("Upgraded to HTTPS")
            }
        }
        return (url, changes)
    }

    static func hostMatches(_ host: String, _ domain: String) -> Bool {
        host == domain || host.hasSuffix("." + domain)
    }

    static func isLocal(_ host: String) -> Bool {
        let host = host.lowercased()
        return host == "localhost" || host.hasSuffix(".local") || host.hasSuffix(".localhost") || host.hasSuffix(".test")
            || host.allSatisfy { $0.isNumber || $0 == "." || $0 == ":" || $0 == "[" || $0 == "]" }
    }

    static func unwrap(_ url: URL) -> URL? {
        guard let host = url.host()?.lowercased(),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        for redirector in redirectors where hostMatches(host, redirector.host) {
            if let path = redirector.path, !parts.path.hasPrefix(path) { continue }
            for name in redirector.parameters {
                // queryItems decodes percent escapes once, which is what the wrapped link needs.
                if let value = parts.queryItems?.first(where: { $0.name == name })?.value,
                   let inner = URL(string: value), let scheme = inner.scheme?.lowercased(),
                   scheme == "http" || scheme == "https", inner.host() != nil {
                    return inner
                }
            }
        }
        return nil
    }

    static func removeTracking(_ url: URL) -> (URL, [String])? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = parts.percentEncodedQueryItems, !items.isEmpty else { return nil }
        let host = url.host()?.lowercased() ?? ""
        let siteParameters = siteTrackingParameters.first { hostMatches(host, $0.key) }?.value ?? []
        var removed: [String] = []
        let kept = items.filter { item in
            let name = item.name.lowercased()
            let isTracking = name.hasPrefix("utm_") || trackingParameters.contains(name) || siteParameters.contains(name)
            if isTracking { removed.append(item.name) }
            return !isTracking
        }
        guard !removed.isEmpty else { return nil }
        parts.percentEncodedQueryItems = kept.isEmpty ? nil : kept
        guard let cleaned = parts.url else { return nil }
        return (cleaned, removed)
    }

    /// Returns nil when the rule doesn't apply or can't work.
    public static func apply(_ rewrite: RewriteRule, to url: URL) -> URL? {
        switch rewrite.kind {
        case .domain:
            guard let from = LinkCondition.normalizedDomain(rewrite.find),
                  let to = LinkCondition.normalizedDomain(rewrite.replace),
                  let host = url.host()?.lowercased(), host == from || host == "www." + from,
                  var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
            parts.host = to
            return parts.url
        case .regex:
            guard !rewrite.find.isEmpty,
                  let regex = try? NSRegularExpression(pattern: rewrite.find, options: .caseInsensitive) else { return nil }
            let link = url.absoluteString
            let range = NSRange(link.startIndex..., in: link)
            guard regex.firstMatch(in: link, range: range) != nil else { return nil }
            let result = regex.stringByReplacingMatches(in: link, range: range, withTemplate: rewrite.replace)
            // A rewrite must still give a web link, or it could open something else entirely.
            guard let changed = URL(string: result), ["http", "https"].contains(changed.scheme?.lowercased() ?? "")
            else { return nil }
            return changed
        }
    }
}
