import CryptoKit
import Foundation

/// Checksums and HMACs for text and files.
public enum HashAlgorithm: String, CaseIterable, Sendable, Identifiable {
    case md5 = "MD5"
    case sha1 = "SHA-1"
    case sha256 = "SHA-256"
    case sha384 = "SHA-384"
    case sha512 = "SHA-512"

    public var id: String { rawValue }

    /// MD5 and SHA-1 are broken for security, but still used to check downloads.
    public var isWeak: Bool { self == .md5 || self == .sha1 }

    public var hexLength: Int {
        switch self {
        case .md5: 32
        case .sha1: 40
        case .sha256: 64
        case .sha384: 96
        case .sha512: 128
        }
    }
}

public enum HashCalculator {
    public static func digest(_ data: Data, _ algorithm: HashAlgorithm) -> Data {
        switch algorithm {
        case .md5: Data(Insecure.MD5.hash(data: data))
        case .sha1: Data(Insecure.SHA1.hash(data: data))
        case .sha256: Data(SHA256.hash(data: data))
        case .sha384: Data(SHA384.hash(data: data))
        case .sha512: Data(SHA512.hash(data: data))
        }
    }

    public static func hmac(_ data: Data, key: Data, _ algorithm: HashAlgorithm) -> Data {
        let key = SymmetricKey(data: key)
        return switch algorithm {
        case .md5: Data(HMAC<Insecure.MD5>.authenticationCode(for: data, using: key))
        case .sha1: Data(HMAC<Insecure.SHA1>.authenticationCode(for: data, using: key))
        case .sha256: Data(HMAC<SHA256>.authenticationCode(for: data, using: key))
        case .sha384: Data(HMAC<SHA384>.authenticationCode(for: data, using: key))
        case .sha512: Data(HMAC<SHA512>.authenticationCode(for: data, using: key))
        }
    }

    /// Reads the file in pieces, so large files don't fill memory. Checks for cancellation between pieces.
    public static func digests(ofFile url: URL, _ algorithms: [HashAlgorithm]) throws -> [HashAlgorithm: Data] {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var md5 = Insecure.MD5(), sha1 = Insecure.SHA1(), sha256 = SHA256(), sha384 = SHA384(), sha512 = SHA512()
        let wanted = Set(algorithms)
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            try Task.checkCancellation()
            if wanted.contains(.md5) { md5.update(data: chunk) }
            if wanted.contains(.sha1) { sha1.update(data: chunk) }
            if wanted.contains(.sha256) { sha256.update(data: chunk) }
            if wanted.contains(.sha384) { sha384.update(data: chunk) }
            if wanted.contains(.sha512) { sha512.update(data: chunk) }
        }
        var result: [HashAlgorithm: Data] = [:]
        for algorithm in algorithms {
            result[algorithm] = switch algorithm {
            case .md5: Data(md5.finalize())
            case .sha1: Data(sha1.finalize())
            case .sha256: Data(sha256.finalize())
            case .sha384: Data(sha384.finalize())
            case .sha512: Data(sha512.finalize())
            }
        }
        return result
    }

    public static func hex(_ data: Data, uppercase: Bool = false) -> String {
        data.map { String(format: uppercase ? "%02X" : "%02x", $0) }.joined()
    }

    /// Finds a checksum in pasted text, such as the contents of a `.sha256` file ("hash  name").
    /// Returns it in lowercase, or nil if there isn't one of a known length.
    public static func expectedChecksum(in text: String) -> String? {
        let lengths = Set(HashAlgorithm.allCases.map(\.hexLength))
        for word in text.split(whereSeparator: { $0.isWhitespace || $0 == "=" || $0 == "(" || $0 == ")" || $0 == "*" }) {
            let word = word.lowercased()
            if lengths.contains(word.count), word.allSatisfy(\.isHexDigit) { return word }
        }
        return nil
    }

    /// The line for one file in a list of checksums. Understands "hash  name", "hash *name" and
    /// "SHA256 (name) = hash". The name must match exactly, so app.dmg doesn't pick myapp.dmg.
    public static func checksumLine(for fileName: String, in text: String) -> String? {
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            var name: Substring?
            if let open = trimmed.firstIndex(of: "("), let close = trimmed.range(of: ") =", options: .backwards)?.lowerBound,
               open < close {
                name = trimmed[trimmed.index(after: open)..<close]
            } else if let space = trimmed.firstIndex(where: \.isWhitespace) {
                var rest = trimmed[space...].drop(while: \.isWhitespace)
                if rest.first == "*" { rest = rest.dropFirst() }
                name = rest
            }
            guard let name else { continue }
            // Lists often include a folder, such as ./dist/app.dmg.
            if name == fileName || name.hasSuffix("/" + fileName) { return String(line) }
        }
        return nil
    }

    /// Which of these results matches the expected checksum, if any. Case doesn't matter.
    public static func match(_ expected: String, in results: [HashAlgorithm: Data]) -> HashAlgorithm? {
        let expected = expected.lowercased()
        return HashAlgorithm.allCases.first { results[$0].map { hex($0) } == expected }
    }
}
