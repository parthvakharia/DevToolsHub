import Foundation
import Observation

/// A release version such as 0.2.0.
public struct AppVersion: Comparable, Sendable, CustomStringConvertible {
    private let parts: [Int]

    /// Accepts "0.2.0" and "v0.2.0". Nil for anything else, such as "v1.0-beta".
    public init?(_ text: String) {
        let numbers = (text.hasPrefix("v") ? text.dropFirst() : text[...]).split(separator: ".", omittingEmptySubsequences: false)
        let parts = numbers.compactMap { $0.allSatisfy(\.isNumber) ? Int($0) : nil }
        guard !parts.isEmpty, parts.count == numbers.count else { return nil }
        self.parts = parts
    }

    public var description: String { parts.map(String.init).joined(separator: ".") }

    public static func < (first: AppVersion, second: AppVersion) -> Bool { first.compare(second) < 0 }
    public static func == (first: AppVersion, second: AppVersion) -> Bool { first.compare(second) == 0 }

    /// Missing numbers count as 0, so 1.2 and 1.2.0 are the same.
    private func compare(_ other: AppVersion) -> Int {
        for index in 0..<max(parts.count, other.parts.count) {
            let mine = index < parts.count ? parts[index] : 0
            let theirs = index < other.parts.count ? other.parts[index] : 0
            if mine != theirs { return mine < theirs ? -1 : 1 }
        }
        return 0
    }
}

/// Asks GitHub for the latest release. This is the app's only network request, and it runs only when
/// the user asks for it.
@MainActor
@Observable
public final class UpdateChecker {
    public enum Status: Equatable, Sendable {
        case idle
        case checking
        case upToDate
        case available(AppVersion)
        case failed(String)
    }

    public private(set) var status = Status.idle

    @ObservationIgnored private let current: AppVersion?
    @ObservationIgnored private let fetch: @Sendable () async throws -> (Data, Int)

    /// `fetch` returns the response and its HTTP status, and can be replaced in tests.
    public init(current: String, fetch: @escaping @Sendable () async throws -> (Data, Int)) {
        self.current = AppVersion(current)
        self.fetch = fetch
    }

    public convenience init(current: String, repository: String) {
        self.init(current: current) {
            var request = URLRequest(
                url: URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!, timeoutInterval: 15)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("DevToolsHub", forHTTPHeaderField: "User-Agent")
            // Ephemeral, so no cookies or cache are kept.
            let session = URLSession(configuration: .ephemeral)
            defer { session.finishTasksAndInvalidate() }
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
    }

    public func check() async {
        guard status != .checking else { return }
        status = .checking
        status = await result()
    }

    private struct Release: Decodable { let tag_name: String }

    private func result() async -> Status {
        do {
            let (data, code) = try await fetch()
            if code == 403 || code == 429 { return .failed("GitHub is limiting requests. Try again later.") }
            guard code == 200, let release = try? JSONDecoder().decode(Release.self, from: data),
                  let latest = AppVersion(release.tag_name), let current else {
                return .failed("Couldn’t read the latest version from GitHub.")
            }
            return latest > current ? .available(latest) : .upToDate
        } catch {
            return .failed("Couldn’t reach GitHub. Check your internet connection.")
        }
    }
}
