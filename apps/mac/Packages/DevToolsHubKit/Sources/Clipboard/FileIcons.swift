import Foundation

/// Picks an icon for a file from its name, like VS Code does. See Vendor/file-icons.
public struct FileIcons: Decodable, Sendable {
    let file: String
    let folder: String
    let extensions: [String: String]
    let names: [String: String]
    let icons: [String: String]

    public static let shared: FileIcons? = {
        guard let url = Bundle.module.url(forResource: "file-icons", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(FileIcons.self, from: data)
    }()

    /// The icon's name, such as "swift" or "docker".
    public func iconName(for fileName: String, isFolder: Bool = false) -> String {
        if isFolder { return folder }
        let name = fileName.lowercased()
        if let icon = names[name] { return icon }
        // Try the longest ending first, so "app.test.ts" is a test and not just TypeScript.
        var rest = name[...]
        while let dot = rest.firstIndex(of: ".") {
            rest = rest[rest.index(after: dot)...]
            if let icon = extensions[String(rest)] { return icon }
        }
        return file
    }

    public func svg(named icon: String) -> Data? { icons[icon].map { Data($0.utf8) } }
}
