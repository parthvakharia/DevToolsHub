import Foundation

/// Uses Swift's system random generator, which is cryptographically secure on macOS.
public struct PasswordGenerator: Equatable, Sendable {
    public static let lengthRange = 4...128

    public var length = 20
    public var lowercase = true
    public var uppercase = true
    public var digits = true
    public var symbols = true
    public var avoidsLookalikes = false

    public init() {}

    var characterSets: [[Character]] {
        var sets: [String] = []
        if lowercase { sets.append("abcdefghijklmnopqrstuvwxyz") }
        if uppercase { sets.append("ABCDEFGHIJKLMNOPQRSTUVWXYZ") }
        if digits { sets.append("0123456789") }
        if symbols { sets.append("!@#$%^&*()-_=+[]{};:,.?/|") }
        return sets.map { set in set.filter { !avoidsLookalikes || !"O0oIl1|".contains($0) } }
    }

    private var safeLength: Int {
        min(max(length, Self.lengthRange.lowerBound), Self.lengthRange.upperBound)
    }

    /// Returns nil when no kind of character is turned on.
    public func generate() -> String? {
        let sets = characterSets
        let alphabet = sets.flatMap { $0 }
        guard !alphabet.isEmpty else { return nil }
        // Retry until every chosen kind appears. Forcing one of each in would make some
        // passwords likelier than others.
        while true {
            let password = (0..<safeLength).map { _ in alphabet.randomElement()! }
            if sets.allSatisfy({ set in password.contains { set.contains($0) } }) {
                return String(password)
            }
        }
    }

    /// Bits of randomness: log2 of how many different passwords these options can produce.
    public var entropy: Double {
        let sizes = characterSets.map(\.count)
        let total = sizes.reduce(0, +)
        guard total > 0 else { return 0 }
        // Count passwords containing every kind by adding and subtracting those missing some.
        var possible = 0.0
        for mask in 0..<(1 << sizes.count) {
            let missing = sizes.indices.filter { mask >> $0 & 1 == 1 }
            let remaining = total - missing.reduce(0) { $0 + sizes[$1] }
            possible += (missing.count.isMultiple(of: 2) ? 1 : -1) * pow(Double(remaining), Double(safeLength))
        }
        return log2(possible)
    }

    public enum Strength: String, Sendable {
        case weak = "Weak", fair = "Fair", strong = "Strong", veryStrong = "Very strong"
    }

    public var strength: Strength {
        switch entropy {
        case ..<50: .weak
        case ..<75: .fair
        case ..<110: .strong
        default: .veryStrong
        }
    }
}
