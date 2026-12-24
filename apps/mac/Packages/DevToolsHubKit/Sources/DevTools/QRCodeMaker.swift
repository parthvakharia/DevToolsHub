import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// Makes QR codes on this Mac, with no network.
public enum QRCodeMaker {
    public enum Correction: String, CaseIterable, Sendable, Identifiable {
        case low = "L", medium = "M", quartile = "Q", high = "H"
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .low: "Low (7%)"
            case .medium: "Medium (15%)"
            case .quartile: "Quartile (25%)"
            case .high: "High (30%)"
            }
        }
    }

    /// The most a QR code holds, in bytes, at the lowest correction level.
    public static let byteLimit = 2_953

    /// A black-on-white image, scaled with whole pixels so it stays sharp. Nil if the text is empty or too long.
    public static func image(for text: String, correction: Correction = .medium, scale: Int = 10) -> CGImage? {
        let data = Data(text.utf8)
        guard !data.isEmpty, data.count <= byteLimit else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = correction.rawValue
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: CGFloat(scale), y: CGFloat(scale)))
        return CIContext(options: [.useSoftwareRenderer: false]).createCGImage(scaled, from: scaled.extent)
    }

    /// Swaps localhost or 127.0.0.1 for this Mac's address on the network, so a phone can open it.
    public static func replacingLocalhost(in text: String, with address: String) -> String {
        guard var components = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = components.host?.lowercased(),
              ["localhost", "127.0.0.1", "0.0.0.0", "::1", "[::1]"].contains(host) else { return text }
        components.host = address
        return components.string ?? text
    }

    public static func pointsToLocalhost(_ text: String) -> Bool {
        replacingLocalhost(in: text, with: "192.0.2.1") != text
    }

    /// This Mac's IPv4 address on Wi-Fi or Ethernet, if it has one.
    public static func localNetworkAddress() -> String? {
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let first = pointer else { return nil }
        defer { freeifaddrs(pointer) }
        var candidates: [(name: String, address: String)] = []
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(entry.pointee.ifa_flags)
            guard let socket = entry.pointee.ifa_addr, socket.pointee.sa_family == UInt8(AF_INET),
                  flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(socket, socklen_t(socket.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let address = String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            let name = String(cString: entry.pointee.ifa_name)
            // Skip link-local addresses that phones can't reach.
            guard !address.hasPrefix("169.254.") else { continue }
            candidates.append((name, address))
        }
        // en0 is usually Wi-Fi on a Mac. Prefer en* over VPN tunnels (utun) and bridges.
        return (candidates.first { $0.name == "en0" } ?? candidates.first { $0.name.hasPrefix("en") } ?? candidates.first)?.address
    }
}
