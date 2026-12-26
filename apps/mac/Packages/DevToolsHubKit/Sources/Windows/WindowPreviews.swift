import CoreGraphics
import Foundation
import Observation
@preconcurrency import ScreenCaptureKit

/// Small pictures of windows. Kept in memory only, and needs the Screen Recording permission.
///
/// macOS takes about a tenth of a second for each picture, so a switcher that starts with none looks empty.
/// Pictures are therefore kept between uses and replaced as new ones arrive, and the window in use gets one
/// when you switch to it. Nothing runs on a timer.
@MainActor
@Observable
public final class WindowPreviews {
    /// A window to take a picture of.
    public struct Target: Sendable {
        public let id: CGWindowID
        /// Its size now. macOS's list can be older than the last resize.
        public let size: CGSize

        public init(id: CGWindowID, size: CGSize) {
            self.id = id
            self.size = size
        }
    }

    /// A window with macOS's record of it, which never changes, so it's safe to use from any thread.
    private struct Subject: @unchecked Sendable {
        let target: Target
        let window: SCWindow
    }

    public private(set) var images: [CGWindowID: CGImage] = [:]
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var isShowing = false
    /// macOS's own record of each window, which it needs for a picture. Asking for the list is slow, so it's
    /// kept, and asked for again only when a window isn't in it.
    @ObservationIgnored private var listed: [CGWindowID: SCWindow] = [:]
    @ObservationIgnored private var lastTaken: [CGWindowID: Date] = [:]
    /// Windows already tried in the background. Some never give a picture.
    @ObservationIgnored private var tried: Set<CGWindowID> = []
    @ObservationIgnored private var maxPixels: CGFloat = 640

    public init() {}

    /// Takes new pictures while the switcher shows, starting around the selected window. Old ones stay until
    /// replaced, which also covers minimized windows, since macOS can't always take a picture of those.
    public func update(_ targets: [Target], selected: Int, maxPixels: CGFloat) {
        isShowing = true
        self.maxPixels = maxPixels
        take(Self.nearestFirst(targets, to: selected), atOnce: 2)
    }

    /// Takes pictures ahead of time: of the window in use, and once of any window without one.
    public func prepare(current: CGWindowID?, all targets: [Target]) {
        guard !isShowing, !Self.isScreenLocked else { return }
        let wanted = targets.filter { target in
            if target.id == current { return Date().timeIntervalSince(lastTaken[target.id] ?? .distantPast) > 1 }
            return images[target.id] == nil && !tried.contains(target.id)
        }
        guard !wanted.isEmpty else { return }
        take(wanted.filter { $0.id == current } + wanted.filter { $0.id != current }, atOnce: 1)
    }

    /// Lets go of pictures of closed windows.
    public func forget(allExcept existing: Set<CGWindowID>) {
        if images.keys.contains(where: { !existing.contains($0) }) { images = images.filter { existing.contains($0.key) } }
        listed = listed.filter { existing.contains($0.key) }
        lastTaken = lastTaken.filter { existing.contains($0.key) }
        tried.formIntersection(existing)
    }

    public func stop() {
        task?.cancel()
        isShowing = false
    }

    public func clear() {
        task?.cancel()
        images = [:]
        listed = [:]
        lastTaken = [:]
        tried = []
    }

    /// The selected window, then those next to it, since those are the ones looked at first.
    nonisolated static func nearestFirst<Item>(_ items: [Item], to selected: Int) -> [Item] {
        items.enumerated().sorted {
            let (a, b) = (abs($0.offset - selected), abs($1.offset - selected))
            return a != b ? a < b : $0.offset > $1.offset
        }.map(\.element)
    }

    private func take(_ targets: [Target], atOnce limit: Int) {
        task?.cancel()
        guard CGPreflightScreenCaptureAccess() else { return }
        task = Task { [weak self] in
            // The ones macOS already told us about don't have to wait for the list.
            await self?.capture(targets.filter { self?.listed[$0.id] != nil }, atOnce: limit)
            guard !Task.isCancelled, let self, targets.contains(where: { listed[$0.id] == nil }) else { return }
            guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false),
                  !Task.isCancelled else { return }
            let missing = targets.filter { listed[$0.id] == nil }
            listed = Dictionary(content.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { first, _ in first })
            tried.formUnion(missing.map(\.id))
            await capture(missing.filter { self.listed[$0.id] != nil }, atOnce: limit)
        }
    }

    private func capture(_ targets: [Target], atOnce limit: Int) async {
        let subjects = targets.compactMap { target in listed[target.id].map { Subject(target: target, window: $0) } }
        for await (id, image) in Self.pictures(of: subjects, maxPixels: maxPixels, atOnce: limit) {
            guard !Task.isCancelled else { return }
            tried.insert(id)
            if let image {
                images[id] = image
                lastTaken[id] = Date()
            } else {
                listed[id] = nil // It may have changed, so ask macOS about it again next time.
            }
        }
    }

    /// macOS makes pictures nearly one at a time, so asking for many at once only makes each one wait longer.
    private nonisolated static func pictures(
        of subjects: [Subject], maxPixels: CGFloat, atOnce limit: Int
    ) -> AsyncStream<(CGWindowID, CGImage?)> {
        AsyncStream { continuation in
            let work = Task.detached(priority: limit > 1 ? .userInitiated : .utility) {
                await withTaskGroup(of: Void.self) { group in
                    for (index, subject) in subjects.enumerated() {
                        if index >= limit { await group.next() }
                        guard !Task.isCancelled else { break }
                        group.addTask {
                            let image = await picture(of: subject, maxPixels: maxPixels)
                            // Cancelling makes it fail too, which says nothing about the window.
                            if !Task.isCancelled { continuation.yield((subject.target.id, image)) }
                        }
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in work.cancel() }
        }
    }

    private nonisolated static func picture(of subject: Subject, maxPixels: CGFloat) async -> CGImage? {
        let known = subject.target.size
        let size = known.width > 1 && known.height > 1 ? known : subject.window.frame.size
        guard size.width > 1, size.height > 1 else { return nil }
        let scale = maxPixels / max(size.width, size.height)
        let options = SCStreamConfiguration()
        options.width = max(1, Int(size.width * scale))
        options.height = max(1, Int(size.height * scale))
        options.showsCursor = false
        options.ignoreShadowsSingleWindow = true
        return try? await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(desktopIndependentWindow: subject.window), configuration: options)
    }

    private static var isScreenLocked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }
}
