import AppKit
import Links
import SwiftUI

/// For browsers whose profiles macOS won't let us read. Shows where to allow it, after which they're found
/// as usual. Otherwise the user can hand over the browser's list or type the profiles in. Hidden when
/// nothing is blocked.
struct BlockedProfilesSection: View {
    let links: LinkController
    @State private var editing: InstalledBrowser?
    @State private var errorMessage: String?

    var body: some View {
        let blocked = links.browsers.filter(\.profilesAreBlocked)
        if !blocked.isEmpty {
            Section {
                LabeledContent {
                    Button("Open Settings") { NSWorkspace.shared.open(Self.filesAndFolders) }
                } label: {
                    Label("macOS is hiding your browser profiles", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("Find DevTools Hub in Files & Folders, click the arrow beside it and turn on "
                        + "\(blocked.map(\.name).formatted(.list(type: .and))). Then come back here.")
                }
                ForEach(blocked) { browser in
                    LabeledContent {
                        Button("Choose File…") { chooseList(for: browser) }
                            .help("Read the profiles from \(browser.name)’s own list")
                        Button("Edit…") { editing = browser }
                            .help("Type the profiles in yourself")
                    } label: {
                        Label { Text(browser.name) } icon: { AppIcon(links: links, bundleID: browser.bundleID, size: 18) }
                        Text(browser.profiles.isEmpty ? "No profiles added" : browser.profiles.map(\.name).formatted(.list(type: .and)))
                    }
                }
                if let errorMessage { ErrorLabel(errorMessage) }
            } header: {
                Text("Browser profiles")
            } footer: {
                SettingsFooter("DevTools Hub only reads the list of profiles. If you’d rather not allow it, add them yourself: "
                    + "choose the browser’s own list, or click Edit to type them in.")
            }
            .sheet(item: $editing) { browser in
                ProfileEditor(browser: browser) { links.setProfiles($0, for: browser) }
            }
        }
    }

    private static let filesAndFolders = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!

    /// Picking the file is how the user tells macOS that we may read it.
    private func chooseList(for browser: InstalledBrowser) {
        guard let list = browser.family.profileList() else { return }
        errorMessage = nil
        let panel = NSOpenPanel()
        panel.directoryURL = list
        panel.showsHiddenFiles = true
        panel.message = "Choose “\(list.lastPathComponent)”, where \(browser.name) lists its profiles."
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do {
            let profiles = try browser.family.readProfiles(from: file)
            if profiles.isEmpty {
                errorMessage = "There are no profiles in that file. Choose “\(list.lastPathComponent)”."
            } else {
                links.setProfiles(profiles, for: browser)
            }
        } catch {
            errorMessage = "macOS didn’t allow reading that file. Click Edit to type the profiles in instead."
        }
    }
}

private struct ProfileEditor: View {
    let browser: InstalledBrowser
    let save: ([BrowserProfile]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [Row]

    private struct Row: Identifiable {
        let id = UUID()
        var name = ""
        var folder = ""
    }

    init(browser: InstalledBrowser, save: @escaping ([BrowserProfile]) -> Void) {
        self.browser = browser
        self.save = save
        let rows = browser.profiles.map { Row(name: $0.name, folder: $0.id) }
        _rows = State(initialValue: rows.isEmpty ? [Row()] : rows)
    }

    /// Firefox opens profiles by name; Chrome and its relatives by folder.
    private var usesFolders: Bool { if case .chromium = browser.family { true } else { false } }

    private var profiles: [BrowserProfile] {
        var seen = Set<String>()
        return rows.compactMap { row in
            let name = row.name.trimmingCharacters(in: .whitespaces)
            let id = usesFolders ? row.folder.trimmingCharacters(in: .whitespaces) : name
            guard !id.isEmpty, seen.insert(id).inserted else { return nil }
            return BrowserProfile(id: id, name: name.isEmpty ? id : name)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    ForEach($rows) { $row in
                        HStack {
                            TextField("Name", text: $row.name, prompt: Text("Name, such as Work"))
                            if usesFolders {
                                TextField("Folder", text: $row.folder, prompt: Text("Folder, such as Profile 1"))
                            }
                            Button { rows.removeAll { $0.id == row.id } } label: {
                                Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Remove profile")
                        }
                        .labelsHidden()
                        .autocorrectionDisabled()
                    }
                    Button("Add Profile", systemImage: "plus") { rows.append(Row()) }
                } header: {
                    Text("Profiles in \(browser.name)")
                } footer: {
                    SettingsFooter(usesFolders
                        ? "To find a profile’s folder, open chrome://version in that profile. It’s the last part of Profile Path: "
                            + "“Default” for the first profile, then “Profile 1” and so on."
                        : "Use the names shown on the about:profiles page.")
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    save(profiles)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(width: 480, height: 360)
    }
}
