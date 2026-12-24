import AppKit
import Core
import SwiftUI

/// Facts about this copy of the app.
enum AppInfo {
    static let repository = "brijeshbhakta30/DevToolsHub"
    static let repositoryURL = URL(string: "https://github.com/\(repository)")!
    static let version = value("CFBundleShortVersionString")
    static let build = value("CFBundleVersion")

    private static func value(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "?" }
}

struct AboutView: View {
    let updates: UpdateChecker

    var body: some View {
        Form {
            Section {
                HStack(spacing: 16) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 72, height: 72)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("DevTools Hub").font(.title2.bold())
                        Text("Version \(AppInfo.version) (\(AppInfo.build))")
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        Text("Free and open source, under the MIT license.").foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
            Section {
                LabeledContent {
                    if case .available = updates.status {
                        Link("Download", destination: AppInfo.repositoryURL.appending(path: "releases/latest"))
                            .buttonStyle(.borderedProminent)
                    } else {
                        Button("Check for Updates") { Task { await updates.check() } }
                            .disabled(updates.status == .checking)
                    }
                } label: {
                    updateStatus
                }
            } footer: {
                SettingsFooter("Asks GitHub for the latest version, only when you click the button. "
                    + "Updates aren’t installed for you.")
            }
            Section("Links") {
                link("GitHub repository", "chevron.left.forwardslash.chevron.right", "")
                link("What’s new", "sparkles", "releases")
                link("Report a problem", "exclamationmark.bubble", "issues")
                link("Licenses of included software", "doc.text", "#license")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("About")
    }

    @ViewBuilder private var updateStatus: some View {
        switch updates.status {
        case .idle: Text("Updates")
        case .checking: Text("Checking…")
        case .upToDate:
            Label("You have the latest version", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .available(let version):
            Label("Version \(version.description) is available", systemImage: "arrow.down.circle.fill")
                .foregroundStyle(.tint)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }

    private func link(_ title: String, _ symbol: String, _ path: String) -> some View {
        let separator = path.isEmpty || path.hasPrefix("#") ? "" : "/"
        return Link(destination: URL(string: AppInfo.repositoryURL.absoluteString + separator + path)!) {
            HStack {
                Label(title, systemImage: symbol)
                Spacer()
                Image(systemName: "arrow.up.right").foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
    }
}
