import Foundation
import JavaScriptCore

/// Runs the bundled JavaScript formatters (see Vendor/formatters) in macOS's own JavaScript engine.
/// They have no access to files or the network.
final class ScriptFormatter: @unchecked Sendable {
    static let shared = ScriptFormatter()

    private let lock = NSLock() // Guards `context`.
    private var context: JSContext?

    func run(_ action: String, _ language: FormatLanguage, _ text: String, _ indent: FormatIndent) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let thread = Thread {
                continuation.resume(with: Result { try self.runNow(action, language, text, indent) })
            }
            // Deeply nested documents need more room than a default background thread has.
            thread.stackSize = 8 << 20
            thread.qualityOfService = .userInitiated
            thread.start()
        }
    }

    private func runNow(
        _ action: String, _ language: FormatLanguage, _ text: String, _ indent: FormatIndent
    ) throws -> String {
        lock.lock()
        defer { lock.unlock() }
        let context = try loadedContext()
        var result: Result<String, ToolError>?
        let succeed: @convention(block) (String) -> Void = { result = .success($0) }
        let fail: @convention(block) (String) -> Void = { result = .failure(ToolError($0)) }
        // Pending promises finish before this call returns, so `result` is set by then.
        context.objectForKeyedSubscript("runFormatter").call(withArguments: [
            action, language.rawValue, text, indent.width, indent == .tab,
            unsafeBitCast(succeed, to: AnyObject.self), unsafeBitCast(fail, to: AnyObject.self),
        ])
        guard let result else { throw ToolError("The formatter stopped unexpectedly.") }
        return try result.get()
    }

    private func loadedContext() throws -> JSContext {
        if let context { return context }
        guard let url = Bundle.module.url(forResource: "formatters", withExtension: "js"),
              let context = JSContext()
        else { throw ToolError("The formatter is missing from the app.") }
        context.evaluateScript(try String(contentsOf: url, encoding: .utf8))
        self.context = context
        return context
    }
}
