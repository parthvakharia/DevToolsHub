import AppKit
import Observation

/// Watches for new copies. macOS doesn't announce them, so this checks a counter a few times a second.
@MainActor
@Observable
public final class ClipboardMonitor {
    public enum Status: Equatable, Sendable {
        case off, recording
        /// macOS would ask the user on every copy, or refuse, until they allow it in System Settings.
        case needsPermission
    }

    public private(set) var status = Status.off
    /// Bundle IDs of apps to ignore.
    @ObservationIgnored public var excludedApps: Set<String> = []

    @ObservationIgnored private let history: ClipboardHistory
    @ObservationIgnored private let pasteboard: NSPasteboard
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastChange = 0
    @ObservationIgnored private var lastPrune = Date()

    public init(history: ClipboardHistory, pasteboard: NSPasteboard = .general) {
        self.history = history
        self.pasteboard = pasteboard
    }

    public func start() {
        guard timer == nil else { return }
        lastChange = pasteboard.changeCount // Whatever was copied before turning this on isn't recorded.
        updateStatus()
        let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
        status = .off
    }

    /// Call after putting something on the pasteboard that's already in the history.
    public func ignoreCurrentContents() { lastChange = pasteboard.changeCount }

    private func updateStatus() {
        var allowed = true
        if #available(macOS 15.4, *) {
            // `.default` means macOS hasn't asked yet. Reading then causes at most one prompt.
            allowed = pasteboard.accessBehavior == .default || pasteboard.accessBehavior == .alwaysAllow
        }
        let new: Status = allowed ? .recording : .needsPermission
        if status != new { status = new }
    }

    private func check() {
        if Date().timeIntervalSince(lastPrune) > 3600 {
            lastPrune = Date()
            history.prune()
        }
        updateStatus()
        guard pasteboard.changeCount != lastChange else { return }
        lastChange = pasteboard.changeCount
        let app = NSWorkspace.shared.frontmostApplication
        guard status == .recording, PasteboardReader.shouldKeep(pasteboard),
              !excludedApps.contains(app?.bundleIdentifier ?? "")
        else { return }
        let copiedAt = Date(), source = app?.localizedName
        switch PasteboardReader.read(pasteboard) {
        case .content(let content) where !content.files.isEmpty:
            Task { [history] in
                let thumbnail = await Task.detached { PasteboardReader.fileThumbnail(content.files) }.value
                history.add(content, thumbnail: thumbnail, source: source, copiedAt: copiedAt)
            }
        case .content(let content):
            history.add(content, source: source, copiedAt: copiedAt)
        case .image(let data):
            Task { [history] in
                let image = await Task.detached { PasteboardReader.processImage(data) }.value
                guard let image else { return }
                history.add(
                    image.content, title: image.title, thumbnail: image.thumbnail, source: source, copiedAt: copiedAt)
            }
        case nil: break
        }
    }
}
