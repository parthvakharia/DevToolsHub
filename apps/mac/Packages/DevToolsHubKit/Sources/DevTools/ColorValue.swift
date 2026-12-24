import Foundation

/// An sRGB color, read from and written as HEX, RGB and HSL.
public struct ColorValue: Equatable, Sendable {
    /// Each 0–1.
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = Self.clamp(red)
        self.green = Self.clamp(green)
        self.blue = Self.clamp(blue)
        self.alpha = Self.clamp(alpha)
    }

    static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 1)
    }

    // MARK: - Reading

    /// Accepts #rgb, #rgba, #rrggbb, #rrggbbaa (with or without #), rgb()/rgba() and hsl()/hsla(),
    /// with commas or spaces, and percentages.
    public static func parse(_ text: String) -> ColorValue? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !text.isEmpty else { return nil }
        if text.hasPrefix("rgb") { return parseFunction(text, hsl: false) }
        if text.hasPrefix("hsl") { return parseFunction(text, hsl: true) }
        return parseHex(text)
    }

    static func parseHex(_ text: String) -> ColorValue? {
        var hex = text.hasPrefix("#") ? String(text.dropFirst()) : text
        if hex.hasPrefix("0x") { hex = String(hex.dropFirst(2)) }
        guard [3, 4, 6, 8].contains(hex.count), hex.allSatisfy(\.isHexDigit) else { return nil }
        if hex.count <= 4 { hex = hex.map { "\($0)\($0)" }.joined() }
        guard let value = UInt64(hex, radix: 16) else { return nil }
        let hasAlpha = hex.count == 8
        let shifted = hasAlpha ? value : value << 8 | 0xFF
        return ColorValue(
            red: Double((shifted >> 24) & 0xFF) / 255,
            green: Double((shifted >> 16) & 0xFF) / 255,
            blue: Double((shifted >> 8) & 0xFF) / 255,
            alpha: Double(shifted & 0xFF) / 255
        )
    }

    static func parseFunction(_ text: String, hsl: Bool) -> ColorValue? {
        guard let open = text.firstIndex(of: "("), text.hasSuffix(")") else { return nil }
        let name = text[..<open]
        guard ["rgb", "rgba", "hsl", "hsla"].contains(name) else { return nil }
        let inside = text[text.index(after: open)..<text.index(before: text.endIndex)]
        // "rgb(1 2 3 / 50%)" and "rgb(1, 2, 3, 0.5)" both work.
        let tokens = inside.replacingOccurrences(of: "/", with: " ").replacingOccurrences(of: ",", with: " ")
            .split(whereSeparator: \.isWhitespace).map(String.init)
        guard tokens.count == 3 || tokens.count == 4 else { return nil }
        func number(_ token: String) -> (Double, Bool)? {
            let isPercent = token.hasSuffix("%")
            var raw = isPercent ? String(token.dropLast()) : token
            if raw.hasSuffix("deg") { raw = String(raw.dropLast(3)) }
            guard let value = Double(raw), value.isFinite else { return nil }
            return (value, isPercent)
        }
        guard let parsed = Optional(tokens.compactMap(number)), parsed.count == tokens.count else { return nil }
        var alpha = 1.0
        if parsed.count == 4 { alpha = parsed[3].1 ? parsed[3].0 / 100 : parsed[3].0 }
        guard (0...1).contains(alpha) else { return nil }
        if hsl {
            let hue = parsed[0].0.truncatingRemainder(dividingBy: 360)
            guard parsed[1].1 || parsed[1].0 <= 1, parsed[2].1 || parsed[2].0 <= 1 else {
                // Saturation and lightness need % unless written as 0–1.
                return nil
            }
            let saturation = parsed[1].1 ? parsed[1].0 / 100 : parsed[1].0
            let lightness = parsed[2].1 ? parsed[2].0 / 100 : parsed[2].0
            guard (0...1).contains(saturation), (0...1).contains(lightness) else { return nil }
            return fromHSL(hue: hue < 0 ? hue + 360 : hue, saturation: saturation, lightness: lightness, alpha: alpha)
        }
        let channels = parsed.prefix(3).map { $0.1 ? $0.0 / 100 : $0.0 / 255 }
        guard channels.allSatisfy({ (0...1).contains($0) }) else { return nil }
        return ColorValue(red: channels[0], green: channels[1], blue: channels[2], alpha: alpha)
    }

    public static func fromHSL(hue: Double, saturation: Double, lightness: Double, alpha: Double = 1) -> ColorValue {
        let c = (1 - abs(2 * lightness - 1)) * saturation
        let h = hue / 60
        let x = c * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1))
        let (r, g, b): (Double, Double, Double) = switch h {
        case ..<1: (c, x, 0)
        case ..<2: (x, c, 0)
        case ..<3: (0, c, x)
        case ..<4: (0, x, c)
        case ..<5: (x, 0, c)
        default: (c, 0, x)
        }
        let m = lightness - c / 2
        return ColorValue(red: r + m, green: g + m, blue: b + m, alpha: alpha)
    }

    // MARK: - Writing

    var bytes: (Int, Int, Int, Int) {
        (Int((red * 255).rounded()), Int((green * 255).rounded()), Int((blue * 255).rounded()), Int((alpha * 255).rounded()))
    }

    /// #RRGGBB, or #RRGGBBAA when not opaque.
    public var hex: String {
        let (r, g, b, a) = bytes
        return a == 255 ? String(format: "#%02X%02X%02X", r, g, b) : String(format: "#%02X%02X%02X%02X", r, g, b, a)
    }

    public var rgb: String {
        let (r, g, b, _) = bytes
        return alpha < 1 ? "rgb(\(r) \(g) \(b) / \(Self.short(alpha)))" : "rgb(\(r) \(g) \(b))"
    }

    public var hsl: (hue: Double, saturation: Double, lightness: Double) {
        let maxValue = max(red, green, blue), minValue = min(red, green, blue)
        let lightness = (maxValue + minValue) / 2
        let delta = maxValue - minValue
        guard delta > 0 else { return (0, 0, lightness) }
        let saturation = delta / (1 - abs(2 * lightness - 1))
        var hue: Double = switch maxValue {
        case red: ((green - blue) / delta).truncatingRemainder(dividingBy: 6)
        case green: (blue - red) / delta + 2
        default: (red - green) / delta + 4
        }
        hue *= 60
        if hue < 0 { hue += 360 }
        return (hue, min(saturation, 1), lightness)
    }

    public var hslString: String {
        let (h, s, l) = hsl
        let body = "\(Int(h.rounded()) % 360) \(Int((s * 100).rounded()))% \(Int((l * 100).rounded()))%"
        return alpha < 1 ? "hsl(\(body) / \(Self.short(alpha)))" : "hsl(\(body))"
    }

    /// For SwiftUI: Color(red:green:blue:)
    public var swiftUI: String {
        "Color(red: \(Self.short(red)), green: \(Self.short(green)), blue: \(Self.short(blue))\(alpha < 1 ? ", opacity: \(Self.short(alpha))" : ""))"
    }

    static func short(_ value: Double) -> String {
        let rounded = (value * 1000).rounded() / 1000
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)
    }

    // MARK: - Contrast

    /// WCAG 2 relative luminance.
    public var luminance: Double {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// From 1 to 21. Transparent colors are placed over the other color first.
    public static func contrast(_ foreground: ColorValue, _ background: ColorValue) -> Double {
        let background = background.over(.white)
        let foreground = foreground.over(background)
        let a = foreground.luminance, b = background.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    public static let white = ColorValue(red: 1, green: 1, blue: 1)
    public static let black = ColorValue(red: 0, green: 0, blue: 0)

    func over(_ base: ColorValue) -> ColorValue {
        guard alpha < 1 else { return self }
        return ColorValue(
            red: red * alpha + base.red * (1 - alpha),
            green: green * alpha + base.green * (1 - alpha),
            blue: blue * alpha + base.blue * (1 - alpha)
        )
    }

    public struct ContrastGrade: Equatable, Sendable {
        public let ratio: Double
        public var normalAA: Bool { ratio >= 4.5 }
        public var normalAAA: Bool { ratio >= 7 }
        public var largeAA: Bool { ratio >= 3 }
        public var largeAAA: Bool { ratio >= 4.5 }
    }

    public static func grade(_ foreground: ColorValue, on background: ColorValue) -> ContrastGrade {
        ContrastGrade(ratio: contrast(foreground, background))
    }
}
