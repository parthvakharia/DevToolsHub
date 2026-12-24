import CoreGraphics
import Observation
@preconcurrency import ScreenCaptureKit

/// Small pictures of windows. Kept in memory only, and needs the Screen Recording permission.
@MainActor
@Observable
public final class WindowPreviews {
    public private(set) var images: [CGWindowID: CGImage] = [:]
    @ObservationIgnored private var task: Task<Void, Never>?

    public init() {}

    /// Takes new pictures in the given order. Old ones stay until replaced, which also covers
    /// minimized windows, since macOS can't take a picture of those.
    public func update(_ ids: [CGWindowID], maxPixels: CGFloat) {
        task?.cancel()
        images = images.filter { ids.contains($0.key) }
        guard CGPreflightScreenCaptureAccess() else { return }
        task = Task { [weak self] in
            for await (id, image) in Self.capture(ids, maxPixels: maxPixels) {
                self?.images[id] = image
            }
        }
    }

    public func stop() { task?.cancel() }

    public func clear() {
        task?.cancel()
        images = [:]
    }

    private nonisolated static func capture(
        _ ids: [CGWindowID], maxPixels: CGFloat
    ) -> AsyncStream<(CGWindowID, CGImage)> {
        AsyncStream { continuation in
            let work = Task.detached(priority: .userInitiated) {
                defer { continuation.finish() }
                guard let content = try? await SCShareableContent.excludingDesktopWindows(
                    true, onScreenWindowsOnly: false) else { return }
                let windows = Dictionary(content.windows.map { ($0.windowID, $0) }, uniquingKeysWith: { first, _ in first })
                for id in ids {
                    guard !Task.isCancelled else { return }
                    guard let window = windows[id], window.frame.width > 1, window.frame.height > 1 else { continue }
                    let scale = maxPixels / max(window.frame.width, window.frame.height)
                    let options = SCStreamConfiguration()
                    options.width = max(1, Int(window.frame.width * scale))
                    options.height = max(1, Int(window.frame.height * scale))
                    options.showsCursor = false
                    options.ignoreShadowsSingleWindow = true
                    let filter = SCContentFilter(desktopIndependentWindow: window)
                    if let image = try? await SCScreenshotManager.captureImage(
                        contentFilter: filter, configuration: options) {
                        continuation.yield((id, image))
                    }
                }
            }
            continuation.onTermination = { _ in work.cancel() }
        }
    }
}
