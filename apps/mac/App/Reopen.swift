import AppKit

enum Reopen {
    /// Quits, then opens the app again. A small helper waits for it to quit first, since macOS would
    /// otherwise only bring this copy forward.
    @MainActor
    static func now() {
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = [
            "-c",
            // Gives up after 10 seconds, in case something keeps the app open.
            "i=0; while /bin/kill -0 \"$1\" 2>/dev/null; do i=$((i+1)); [ $i -gt 50 ] && exit 1; sleep 0.2; done; exec /usr/bin/open \"$2\"",
            "sh", String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath,
        ]
        do { try helper.run() } catch { return NSSound.beep() }
        NSApp.terminate(nil)
    }
}
