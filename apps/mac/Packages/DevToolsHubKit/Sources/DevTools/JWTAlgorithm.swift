import CryptoKit
import Foundation
import Security

public struct JWTKey: Equatable, Sendable {
    /// A shared secret for HS algorithms, or a PEM key for the others.
    public var text: String
    public var secretIsBase64: Bool

    public init(text: String = "", secretIsBase64: Bool = false) {
        self.text = text
        self.secretIsBase64 = secretIsBase64
    }
}

public enum JWTAlgorithm: String, CaseIterable, Sendable {
    case HS256, HS384, HS512
    case RS256, RS384, RS512
    case PS256, PS384, PS512
    case ES256, ES384, ES512

    public var usesSharedSecret: Bool { rawValue.hasPrefix("HS") }

    func sign(_ data: Data, key: JWTKey) throws -> Data {
        switch self {
        case .HS256: return Data(HMAC<SHA256>.authenticationCode(for: data, using: try secret(key)))
        case .HS384: return Data(HMAC<SHA384>.authenticationCode(for: data, using: try secret(key)))
        case .HS512: return Data(HMAC<SHA512>.authenticationCode(for: data, using: try secret(key)))
        case .ES256: return try ellipticPrivateKey(key, P256.Signing.PrivateKey.init(pemRepresentation:))
            .signature(for: data).rawRepresentation
        case .ES384: return try ellipticPrivateKey(key, P384.Signing.PrivateKey.init(pemRepresentation:))
            .signature(for: data).rawRepresentation
        case .ES512: return try ellipticPrivateKey(key, P521.Signing.PrivateKey.init(pemRepresentation:))
            .signature(for: data).rawRepresentation
        case .RS256, .RS384, .RS512, .PS256, .PS384, .PS512:
            let privateKey = try RSAKey.privateKey(PEM(key.text))
            guard let signature = SecKeyCreateSignature(privateKey, rsaAlgorithm, data as CFData, nil) else {
                throw ToolError("Couldn’t sign with this RSA key. It may be too short for \(rawValue).")
            }
            return signature as Data
        }
    }

    func verify(_ signature: Data, of data: Data, key: JWTKey) throws -> Bool {
        switch self {
        case .HS256:
            return HMAC<SHA256>.isValidAuthenticationCode(signature, authenticating: data, using: try secret(key))
        case .HS384:
            return HMAC<SHA384>.isValidAuthenticationCode(signature, authenticating: data, using: try secret(key))
        case .HS512:
            return HMAC<SHA512>.isValidAuthenticationCode(signature, authenticating: data, using: try secret(key))
        case .ES256:
            let publicKey = try ellipticPublicKey(
                key, P256.Signing.PublicKey.init(pemRepresentation:),
                P256.Signing.PublicKey.init(x963Representation:)
            ) { try P256.Signing.PrivateKey(pemRepresentation: $0).publicKey }
            guard let parsed = try? P256.Signing.ECDSASignature(rawRepresentation: signature) else { return false }
            return publicKey.isValidSignature(parsed, for: data)
        case .ES384:
            let publicKey = try ellipticPublicKey(
                key, P384.Signing.PublicKey.init(pemRepresentation:),
                P384.Signing.PublicKey.init(x963Representation:)
            ) { try P384.Signing.PrivateKey(pemRepresentation: $0).publicKey }
            guard let parsed = try? P384.Signing.ECDSASignature(rawRepresentation: signature) else { return false }
            return publicKey.isValidSignature(parsed, for: data)
        case .ES512:
            let publicKey = try ellipticPublicKey(
                key, P521.Signing.PublicKey.init(pemRepresentation:),
                P521.Signing.PublicKey.init(x963Representation:)
            ) { try P521.Signing.PrivateKey(pemRepresentation: $0).publicKey }
            guard let parsed = try? P521.Signing.ECDSASignature(rawRepresentation: signature) else { return false }
            return publicKey.isValidSignature(parsed, for: data)
        case .RS256, .RS384, .RS512, .PS256, .PS384, .PS512:
            let publicKey = try RSAKey.publicKey(PEM(key.text))
            return SecKeyVerifySignature(publicKey, rsaAlgorithm, data as CFData, signature as CFData, nil)
        }
    }

    private func secret(_ key: JWTKey) throws -> SymmetricKey {
        guard !key.text.isEmpty else { throw ToolError("Enter the shared secret.") }
        // Using a public key as a shared secret is a known way to forge tokens.
        if key.text.contains("-----BEGIN ") {
            throw ToolError("\(rawValue) needs a shared secret, not a PEM key.")
        }
        return SymmetricKey(data: key.secretIsBase64 ? try Base64Codec.decode(key.text) : Data(key.text.utf8))
    }

    private var curveName: String {
        switch self {
        case .ES384: "P-384"
        case .ES512: "P-521"
        default: "P-256"
        }
    }

    private func ellipticPrivateKey<Key>(_ key: JWTKey, _ make: (String) throws -> Key) throws -> Key {
        let pem = try PEM(key.text)
        guard pem.isPrivate else { throw ToolError("Signing needs a private key.") }
        do { return try make(pem.text) }
        catch { throw ToolError("\(rawValue) needs an EC private key on the \(curveName) curve.") }
    }

    private func ellipticPublicKey<Key>(
        _ key: JWTKey, _ make: (String) throws -> Key, _ fromPoint: (Data) throws -> Key,
        _ fromPrivate: (String) throws -> Key
    ) throws -> Key {
        let pem = try PEM(key.text)
        do {
            if pem.isPrivate { return try fromPrivate(pem.text) }
            if pem.label == "CERTIFICATE" {
                guard let point = SecKeyCopyExternalRepresentation(try pem.certificateKey(), nil) else {
                    throw ToolError("")
                }
                return try fromPoint(point as Data)
            }
            return try make(pem.text)
        } catch { throw ToolError("\(rawValue) needs an EC key on the \(curveName) curve.") }
    }

    private var rsaAlgorithm: SecKeyAlgorithm {
        switch self {
        case .RS384: .rsaSignatureMessagePKCS1v15SHA384
        case .RS512: .rsaSignatureMessagePKCS1v15SHA512
        case .PS256: .rsaSignatureMessagePSSSHA256
        case .PS384: .rsaSignatureMessagePSSSHA384
        case .PS512: .rsaSignatureMessagePSSSHA512
        default: .rsaSignatureMessagePKCS1v15SHA256
        }
    }
}

/// The first key or certificate in some PEM text.
struct PEM {
    let label: String
    let data: Data
    let text: String

    var isPrivate: Bool { label.hasSuffix("PRIVATE KEY") }

    init(_ source: String) throws {
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ToolError("Enter a key in PEM format.")
        }
        var rest = source[...]
        while let begin = rest.range(of: "-----BEGIN "),
              let beginEnd = rest[begin.upperBound...].range(of: "-----") {
            let label = String(rest[begin.upperBound..<beginEnd.lowerBound])
            guard let end = rest[beginEnd.upperBound...].range(of: "-----END \(label)-----") else { break }
            let body = String(rest[beginEnd.upperBound..<end.lowerBound])
            if label.contains("ENCRYPTED") || body.contains("ENCRYPTED") {
                throw ToolError("This key is protected by a passphrase. Use an unencrypted key.")
            }
            // Some EC key files start with a separate parameters block.
            if label.hasSuffix("KEY") || label == "CERTIFICATE" {
                guard let data = try? Base64Codec.decode(body) else { throw ToolError("The PEM key is damaged.") }
                self.label = label
                self.data = data
                text = "-----BEGIN \(label)-----\n"
                    + data.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
                    + "\n-----END \(label)-----"
                return
            }
            rest = rest[end.upperBound...]
        }
        throw ToolError("Enter a key in PEM format, starting with -----BEGIN.")
    }

    func certificateKey() throws -> SecKey {
        guard let certificate = SecCertificateCreateWithData(nil, data as CFData),
              let key = SecCertificateCopyKey(certificate)
        else { throw ToolError("Couldn’t read the key in this certificate.") }
        return key
    }
}

/// macOS reads only bare RSA keys, so this removes the wrapper most PEM files have.
enum RSAKey {
    static func privateKey(_ pem: PEM) throws -> SecKey {
        switch pem.label {
        case "RSA PRIVATE KEY": return try make(pem.data, kSecAttrKeyClassPrivate)
        case "PRIVATE KEY":
            var outer = DERReader(pem.data)
            var fields = DERReader(try outer.read(0x30))
            _ = try fields.read(0x02)
            _ = try fields.read(0x30)
            return try make(try fields.read(0x04), kSecAttrKeyClassPrivate)
        default: throw ToolError(pem.isPrivate ? "This isn’t an RSA key." : "Signing needs a private key.")
        }
    }

    static func publicKey(_ pem: PEM) throws -> SecKey {
        if pem.isPrivate {
            guard let key = SecKeyCopyPublicKey(try privateKey(pem)) else { throw ToolError("This isn’t an RSA key.") }
            return key
        }
        switch pem.label {
        case "RSA PUBLIC KEY": return try make(pem.data, kSecAttrKeyClassPublic)
        case "PUBLIC KEY":
            var outer = DERReader(pem.data)
            var fields = DERReader(try outer.read(0x30))
            _ = try fields.read(0x30)
            return try make(try fields.read(0x03).dropFirst(), kSecAttrKeyClassPublic)
        case "CERTIFICATE":
            let key = try pem.certificateKey()
            let attributes = SecKeyCopyAttributes(key) as? [CFString: Any]
            guard attributes?[kSecAttrKeyType] as? String == kSecAttrKeyTypeRSA as String else {
                throw ToolError("This isn’t an RSA certificate.")
            }
            return key
        default: throw ToolError("This isn’t an RSA key.")
        }
    }

    private static func make(_ data: Data, _ keyClass: CFString) throws -> SecKey {
        let attributes = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: keyClass] as CFDictionary
        guard let key = SecKeyCreateWithData(Data(data) as CFData, attributes, nil) else {
            throw ToolError("This isn’t a valid RSA key.")
        }
        return key
    }
}

/// Just enough DER to step through a key file's outer structure.
private struct DERReader {
    private var bytes: ArraySlice<UInt8>
    init(_ data: Data) { bytes = Array(data)[...] }

    mutating func read(_ tag: UInt8) throws -> Data {
        guard bytes.popFirst() == tag, let first = bytes.popFirst() else { throw Self.error }
        var length = Int(first)
        if first & 0x80 != 0 {
            let count = Int(first & 0x7F)
            guard (1...4).contains(count), bytes.count >= count else { throw Self.error }
            length = bytes.prefix(count).reduce(0) { $0 << 8 | Int($1) }
            bytes = bytes.dropFirst(count)
        }
        guard bytes.count >= length else { throw Self.error }
        defer { bytes = bytes.dropFirst(length) }
        return Data(bytes.prefix(length))
    }

    private static let error = ToolError("The key isn’t a valid RSA key.")
}
