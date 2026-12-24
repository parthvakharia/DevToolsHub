import Foundation

public struct UUIDGenerator: Equatable, Sendable {
    public enum Version: String, CaseIterable, Sendable {
        case v4 = "v4 (random)"
        case v7 = "v7 (time-ordered)"
    }

    public static let countRange = 1...1000

    public var version = Version.v4
    public var count = 1
    public var uppercase = false
    public var hyphens = true

    public init() {}

    public func generate(now: Date = Date()) -> [String] {
        let count = min(max(count, Self.countRange.lowerBound), Self.countRange.upperBound)
        // v7 leaves 12 bits after the timestamp. Counting up in them keeps a batch in order.
        let firstCounter = UInt16.random(in: 0...UInt16(0x0FFF - Self.countRange.upperBound))
        return (0..<count).map { index in
            let uuid = switch version {
            case .v4: UUID()
            case .v7: Self.v7(now: now, counter: firstCounter + UInt16(index))
            }
            var text = uppercase ? uuid.uuidString : uuid.uuidString.lowercased()
            if !hyphens { text.removeAll { $0 == "-" } }
            return text
        }
    }

    /// Layout from RFC 9562: 48-bit milliseconds, version, counter, variant, random.
    static func v7(now: Date, counter: UInt16) -> UUID {
        let milliseconds = UInt64(max(0, now.timeIntervalSince1970 * 1000))
        var bytes = (0..<16).map { _ in UInt8.random(in: .min ... .max) }
        for index in 0..<6 {
            bytes[index] = UInt8(truncatingIfNeeded: milliseconds >> UInt64(8 * (5 - index)))
        }
        bytes[6] = 0x70 | UInt8(counter >> 8 & 0x0F)
        bytes[7] = UInt8(counter & 0xFF)
        bytes[8] = 0x80 | (bytes[8] & 0x3F)
        return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }
}
