import Foundation
import JavaScriptCore

/// Runs JavaScript conditions in macOS's own engine, with no access to files or the network.
/// Each one gets `url` (like a browser URL object plus `params`), `app` ({ bundleId, name }) and
/// `keys` ({ shift, option, command, control }). A condition is an expression, or a function body with `return`.
public final class LinkScript {
    private var context: JSContext?

    public init() {}

    /// Stops a runaway script, such as an endless loop. The function isn't in the public headers,
    /// so it's looked up at run time and skipped if it's missing.
    private typealias SetTimeLimit = @convention(c) (
        JSContextGroupRef, Double, (@convention(c) (JSContextRef?, UnsafeMutableRawPointer?) -> Bool)?,
        UnsafeMutableRawPointer?
    ) -> Void

    private static let setTimeLimit: SetTimeLimit? = {
        guard let handle = dlopen(nil, RTLD_NOW),
              let symbol = dlsym(handle, "JSContextGroupSetExecutionTimeLimit") else { return nil }
        return unsafeBitCast(symbol, to: SetTimeLimit.self)
    }()

    static func body(of source: String) -> String {
        source.range(of: #"\breturn\b"#, options: .regularExpression) != nil ? source : "return (\(source)\n);"
    }

    /// A message if the script can't be parsed.
    public static func syntaxProblem(_ source: String) -> String? {
        guard let context = JSContext() else { return nil }
        context.setObject(body(of: source), forKeyedSubscript: "__source" as NSString)
        let error = context.evaluateScript("try { new Function('url', 'app', 'keys', __source); null } catch (e) { String(e) }")
        guard let error, !error.isNull, !error.isUndefined else { return nil }
        return error.toString()
    }

    public func evaluate(_ source: String, url: URL, context linkContext: LinkContext) -> Bool {
        guard let context = makeContext() else { return false }
        context.exception = nil
        let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        var params: [String: String] = [:]
        for item in parts?.queryItems ?? [] where params[item.name] == nil { params[item.name] = item.value ?? "" }
        let urlObject: [String: Any] = [
            "href": url.absoluteString, "protocol": (url.scheme ?? "") + ":", "host": parts?.host.map { host in
                parts?.port.map { "\(host):\($0)" } ?? host } ?? "",
            "hostname": url.host() ?? "", "port": parts?.port.map(String.init) ?? "", "pathname": parts?.path ?? "",
            "search": parts?.query.map { "?" + $0 } ?? "", "hash": parts?.fragment.map { "#" + $0 } ?? "",
            "params": params,
        ]
        let app: Any = linkContext.sourceBundleID.map {
            ["bundleId": $0, "name": linkContext.sourceName ?? ""] as [String: Any]
        } ?? NSNull()
        let keys = [
            "shift": linkContext.modifiers.contains(.shift), "option": linkContext.modifiers.contains(.option),
            "command": linkContext.modifiers.contains(.command), "control": linkContext.modifiers.contains(.control),
        ]
        context.setObject(Self.body(of: source), forKeyedSubscript: "__source" as NSString)
        guard let function = context.evaluateScript("new Function('url', 'app', 'keys', __source)"),
              context.exception == nil,
              let result = function.call(withArguments: [urlObject, app, keys]), context.exception == nil
        else {
            // Start fresh next time, in case the script was stopped or left the context in a bad state.
            self.context = nil
            return false
        }
        return result.toBool()
    }

    private func makeContext() -> JSContext? {
        if let context { return context }
        guard let context = JSContext() else { return nil }
        if let setTimeLimit = Self.setTimeLimit {
            setTimeLimit(JSContextGetGroup(context.jsGlobalContextRef), 0.25, nil, nil)
        }
        self.context = context
        return context
    }
}
