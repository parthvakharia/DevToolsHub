import Foundation

/// What happens to one link, and why.
public struct LinkDecision: Hashable, Sendable {
    public enum Reason: Hashable, Sendable {
        case rule(LinkRule)
        /// The keys for the picker were held.
        case askModifiers
        case fallback
    }

    public var original: URL
    /// The link after cleaning and rewrites.
    public var url: URL
    public var changes: [String]
    public var reason: Reason
    /// What to do: open in a browser, or ask. A nil target with `.fallback` means no fallback is set.
    public var action: RuleAction?

    public var rule: LinkRule? {
        if case .rule(let rule) = reason { return rule }
        return nil
    }
}

/// Decides where links go. Rules are checked top to bottom, and the first match wins.
public final class LinkRouter {
    private let script = LinkScript()

    public init() {}

    public func route(_ url: URL, context: LinkContext, settings: LinkSettings) -> LinkDecision {
        let isWeb = ["http", "https"].contains(url.scheme?.lowercased() ?? "")
        let (cleaned, changes) = isWeb ? LinkCleaner.clean(url, settings: settings) : (url, [])
        var decision = LinkDecision(original: url, url: cleaned, changes: changes, reason: .fallback,
                                    action: settings.fallback.map(RuleAction.open))
        if !settings.askModifiers.isEmpty, context.modifiers.isSuperset(of: settings.askModifiers) {
            decision.reason = .askModifiers
            decision.action = .ask
            return decision
        }
        if let rule = firstMatch(for: cleaned, context: context, rules: settings.rules) {
            decision.reason = .rule(rule)
            decision.action = rule.action
        }
        return decision
    }

    public func firstMatch(for url: URL, context: LinkContext, rules: [LinkRule]) -> LinkRule? {
        rules.first { matches($0, url: url, context: context) }
    }

    public func matches(_ rule: LinkRule, url: URL, context: LinkContext) -> Bool {
        guard rule.isEnabled, !rule.conditions.isEmpty else { return false }
        let test = { (condition: LinkCondition) in condition.matches(url, context, script: self.script) }
        return rule.match == .all ? rule.conditions.allSatisfy(test) : rule.conditions.contains(where: test)
    }
}
