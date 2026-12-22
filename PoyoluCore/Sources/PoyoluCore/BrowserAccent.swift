import Foundation

/// Store the exact opaque sRGB value, even if a surface needs a lighter
/// or darker variant. Negative values are reserved for the system choice.
public struct BrowserAccent: Equatable, Sendable {
    public static let key = "poyolu.appearance.accentRGB"
    public static let system = -1
    public let rgb: Int

    public init(_ value: Int) {
        rgb = (0...0xffffff).contains(value) ? value : Self.system
    }

    public init(red: Double, green: Double, blue: Double) {
        func byte(_ component: Double) -> Int {
            Int((min(1, max(0, component)) * 255).rounded())
        }
        self.init(byte(red) << 16 | byte(green) << 8 | byte(blue))
    }

    public var channels: [Double] {
        [16, 8, 0].map { Double((rgb >> $0) & 255) / 255 }
    }

    public static func luminance(_ channels: [Double]) -> Double {
        zip(channels, [0.2126, 0.7152, 0.0722]).reduce(0) { sum, pair in
            let x = pair.0
            return sum + pair.1 * (x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4))
        }
    }

    public func readable(dark: Bool, highContrast: Bool) -> [Double] {
        let base = channels
        let threshold = dark ? (highContrast ? 0.58 : 0.36) : (highContrast ? 0.10 : 0.18)
        func enough(_ color: [Double]) -> Bool {
            let level = Self.luminance(color)
            return dark ? level >= threshold : level <= threshold
        }
        if enough(base) { return base }
        var low = 0.0, high = 1.0
        func mix(_ amount: Double) -> [Double] {
            base.map { $0 * (1 - amount) + (dark ? amount : 0) }
        }
        for _ in 0..<9 {
            let mid = (low + high) / 2
            if enough(mix(mid)) { high = mid } else { low = mid }
        }
        return mix(high)
    }
}
