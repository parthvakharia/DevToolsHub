/// A color for a Space's name. Without one, names use the system's text color.
public enum SpaceColor: String, CaseIterable, Codable, Sendable, Identifiable {
    case red, orange, yellow, green, teal, blue, purple, pink

    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }
}
