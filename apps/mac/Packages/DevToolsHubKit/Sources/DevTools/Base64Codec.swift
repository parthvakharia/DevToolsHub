import Foundation

public enum Base64Codec {
    /// URL-safe output uses - and _ and has no padding, as in JWTs.
    public static func encode(_ data: Data, urlSafe: Bool = false) -> String {
        let text = data.base64EncodedString()
        guard urlSafe else { return text }
        return text.replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Accepts both alphabets, missing padding, line breaks and data: URLs.
    public static func decode(_ text: String) throws -> Data {
        var body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.lowercased().hasPrefix("data:") {
            guard let comma = body.firstIndex(of: ","), body[..<comma].lowercased().hasSuffix(";base64") else {
                throw ToolError("This data: URL isn’t Base64.")
            }
            body = String(body[body.index(after: comma)...])
        }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(body.utf8.count + 3)
        var padding = 0
        for scalar in body.unicodeScalars {
            switch scalar {
            case " ", "\t", "\r", "\n": continue
            case "=": padding += 1
            case "-", "+": bytes.append(UInt8(ascii: "+"))
            case "_", "/": bytes.append(UInt8(ascii: "/"))
            case "A"..."Z", "a"..."z", "0"..."9": bytes.append(UInt8(scalar.value))
            default: throw ToolError("“\(scalar)” isn’t a Base64 character.")
            }
            if padding > 0, scalar != "=" { throw ToolError("There is text after the = padding.") }
        }
        let needed = (4 - bytes.count % 4) % 4
        guard needed != 3, padding == 0 || padding == needed else {
            throw ToolError("The Base64 text is incomplete.")
        }
        bytes.append(contentsOf: repeatElement(UInt8(ascii: "="), count: needed))
        guard let data = Data(base64Encoded: Data(bytes)) else { throw ToolError("This isn’t valid Base64.") }
        return data
    }
}
