import SwiftUI

@main
struct DevToolsHubApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // The menu bar item and main window live in AppDelegate. SwiftUI needs at least one
        // scene, and this one gives us the standard menus (Edit, Window and so on).
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appInfo) {
                    Button("About DevTools Hub") { delegate.showAbout() }
                }
                CommandGroup(replacing: .appSettings) {
                    Button("Settings…") { delegate.showSettings() }
                        .keyboardShortcut(",")
                }
            }
    }
}
