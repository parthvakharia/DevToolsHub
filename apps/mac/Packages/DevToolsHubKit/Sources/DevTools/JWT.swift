import Foundation

/// A decoded token. Decoding doesn't prove who made it: see `JWT.verify`.
public struct JWT: Sendable {
    public let header: String
    public let payload: String
    public let algorithmName: String
    public let expires: Date?
    public let notBefore: Date?
    public let issued: Date?

    let signedPart: Data
    let signature: Data

    public var algorithm: JWTAlgorithm? { JWTAlgorithm(rawValue: algorithmName) }

    public init(_ token: String) throws {
        var text = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("bearer ") {
            text = text.dropFirst(7).trimmingCharacters(in: .whitespaces)
        }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        if parts.count == 5 { throw ToolError("This token is encrypted (JWE), so it can’t be decoded here.") }
        guard parts.count == 3 else {
            throw ToolError("A JWT has three parts separated by dots. This has \(parts.count).")
        }
        let (headerText, headerValues) = try Self.object(parts[0], name: "header")
        let (payloadText, claims) = try Self.object(parts[1], name: "payload")
        header = headerText
        payload = payloadText
        algorithmName = headerValues["alg"] as? String ?? "missing"
        expires = Self.date(claims["exp"])
        notBefore = Self.date(claims["nbf"])
        issued = Self.date(claims["iat"])
        signedPart = Data("\(parts[0]).\(parts[1])".utf8)
        do { signature = try Base64Codec.decode(parts[2]) }
        catch { throw ToolError("The signature isn’t valid Base64.") }
    }

    public enum TimeStatus: Equatable, Sendable { case noExpiry, active, expired, notYetValid }

    public func timeStatus(at now: Date = Date()) -> TimeStatus {
        if let expires, now >= expires { return .expired }
        if let notBefore, now < notBefore { return .notYetValid }
        return expires == nil ? .noExpiry : .active
    }

    /// Checks only the signature, not the dates. Throws when the key can't be used.
    public func verify(key: JWTKey) throws -> Bool {
        if algorithmName.lowercased() == "none" {
            throw ToolError("This token is unsigned (alg: none), so anyone could have made it.")
        }
        guard let algorithm else { throw ToolError("The algorithm “\(algorithmName)” isn’t supported.") }
        return try algorithm.verify(signature, of: signedPart, key: key)
    }

    public static func sign(
        payload: String, algorithm: JWTAlgorithm, key: JWTKey, keyID: String = ""
    ) throws -> String {
        let body = try JSONText.minify(payload)
        guard body.hasPrefix("{") else { throw ToolError("The payload must be a JSON object, like {\"sub\": \"123\"}.") }
        var fields = ["alg": algorithm.rawValue, "typ": "JWT"]
        if !keyID.isEmpty { fields["kid"] = keyID }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let unsigned = Base64Codec.encode(try encoder.encode(fields), urlSafe: true)
            + "." + Base64Codec.encode(Data(body.utf8), urlSafe: true)
        let signature = try algorithm.sign(Data(unsigned.utf8), key: key)
        return unsigned + "." + Base64Codec.encode(signature, urlSafe: true)
    }

    private static func object(_ part: String, name: String) throws -> (String, [String: Any]) {
        guard let data = try? Base64Codec.decode(part) else {
            throw ToolError("The \(name) isn’t valid Base64.")
        }
        guard let values = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = String(data: data, encoding: .utf8)
        else { throw ToolError("The \(name) isn’t a JSON object.") }
        return (try JSONText.format(text), values)
    }

    private static func date(_ value: Any?) -> Date? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return Date(timeIntervalSince1970: number.doubleValue)
    }
}
