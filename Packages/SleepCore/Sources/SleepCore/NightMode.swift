import Foundation

/// How the black night screen behaves. Lives in `config.json` under
/// `nightMode`; every key is optional.
public struct NightModeConfig: Codable, Equatable, Sendable {
    /// Press this long on the black screen to show the controls (a double
    /// tap and coming back to the app show them too).
    public var holdSeconds: Double = 1
    /// The controls hide again after this long.
    public var controlsSeconds: Double = 10
    /// Screen brightness while the night screen is up, 0...1.
    public var brightness: Double = 0
    /// Screen brightness while the controls are shown: at 0 they cannot be
    /// read in daylight.
    public var controlsBrightness: Double = 0.3
    /// Opacity of the controls' text, on black.
    public var controlsOpacity: Double = 0.8
    /// The optional indicator jumps to a new place this often.
    public var indicatorMoveSeconds: Double = 60
    /// Opacity of the optional indicator, on black.
    public var dimOpacity: Double = 0.35

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = NightModeConfig()
        holdSeconds = try c.decodeIfPresent(Double.self, forKey: .holdSeconds) ?? d.holdSeconds
        controlsSeconds = try c.decodeIfPresent(Double.self, forKey: .controlsSeconds) ?? d.controlsSeconds
        brightness = try c.decodeIfPresent(Double.self, forKey: .brightness) ?? d.brightness
        controlsBrightness = try c.decodeIfPresent(Double.self, forKey: .controlsBrightness)
            ?? d.controlsBrightness
        controlsOpacity = try c.decodeIfPresent(Double.self, forKey: .controlsOpacity) ?? d.controlsOpacity
        indicatorMoveSeconds = try c.decodeIfPresent(Double.self, forKey: .indicatorMoveSeconds)
            ?? d.indicatorMoveSeconds
        dimOpacity = try c.decodeIfPresent(Double.self, forKey: .dimOpacity) ?? d.dimOpacity
    }

    public func sanitized() -> NightModeConfig {
        var c = self
        c.holdSeconds = Self.clamp(holdSeconds, 0.5, 10, fallback: 1)
        c.controlsSeconds = Self.clamp(controlsSeconds, 3, 120, fallback: 10)
        c.brightness = Self.clamp(brightness, 0, 1, fallback: 0)
        c.controlsBrightness = Self.clamp(controlsBrightness, 0, 1, fallback: 0.3)
        c.controlsOpacity = Self.clamp(controlsOpacity, 0.05, 1, fallback: 0.8)
        c.indicatorMoveSeconds = Self.clamp(indicatorMoveSeconds, 10, 600, fallback: 60)
        c.dimOpacity = Self.clamp(dimOpacity, 0.05, 1, fallback: 0.35)
        return c
    }

    private static func clamp(_ value: Double, _ low: Double, _ high: Double, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return min(max(value, low), high)
    }
}

/// Where the night screen draws its few lit pixels, so none of them stays
/// in one place: the optional indicator visits every cell of a grid before
/// repeating one, and the controls appear with a small shift each time.
/// Deterministic for a given seed, so it can be tested.
public enum BurnInGuard {
    public static let columns = 4
    public static let rows = 6
    /// The cells cover this part of the screen, in unit coordinates, away
    /// from the Dynamic Island and the rounded corners.
    public static let area = (minX: 0.08, maxX: 0.92, minY: 0.15, maxY: 0.88)

    /// Number of the indicator position in use at `date`.
    public static func slot(at date: Date, moveSeconds: Double) -> Int {
        Int((date.timeIntervalSince1970 / max(moveSeconds, 1)).rounded(.down))
    }

    /// Grid cell for a slot. Two consecutive slots never share a cell.
    public static func cell(slot: Int, seed: UInt64) -> Int {
        let count = columns * rows
        let cycle = slot >= 0 ? slot / count : (slot - count + 1) / count
        let index = slot - cycle * count
        var order = permutation(cycle: cycle, seed: seed)
        // A new cycle must not start where the previous one ended.
        if order[0] == permutation(cycle: cycle - 1, seed: seed)[count - 1] {
            order.swapAt(0, 1)
        }
        return order[index]
    }

    /// Position of the indicator for a slot, in unit coordinates (0...1 from
    /// the top-left corner): a point inside the slot's cell, kept off the
    /// cell's edges.
    public static func position(slot: Int, seed: UInt64) -> (x: Double, y: Double) {
        let cell = cell(slot: slot, seed: seed)
        let column = cell % columns
        let row = cell / columns
        let width = (area.maxX - area.minX) / Double(columns)
        let height = (area.maxY - area.minY) / Double(rows)
        var random = SplitMix64(seed: seed ^ 0x9E37_79B9 ^ UInt64(bitPattern: Int64(slot)))
        let jx = 0.2 + 0.6 * random.nextUnit()
        let jy = 0.2 + 0.6 * random.nextUnit()
        return (area.minX + (Double(column) + jx) * width, area.minY + (Double(row) + jy) * height)
    }

    /// Shift in points for the `reveal`-th appearance of the controls, at
    /// most `limit` in each direction and never zero in both.
    public static func controlsShift(reveal: Int, seed: UInt64, limit: Double = 24) -> (dx: Double, dy: Double) {
        var random = SplitMix64(seed: seed ^ 0xC0FF_EE00 ^ UInt64(bitPattern: Int64(reveal)))
        var dx = (random.nextUnit() * 2 - 1) * limit
        let dy = (random.nextUnit() * 2 - 1) * limit
        if abs(dx) < 2, abs(dy) < 2 {
            dx = dx < 0 ? -limit / 2 : limit / 2
        }
        return (dx, dy)
    }

    private static func permutation(cycle: Int, seed: UInt64) -> [Int] {
        var order = Array(0..<(columns * rows))
        var random = SplitMix64(seed: seed &+ UInt64(bitPattern: Int64(cycle)) &* 0x2545_F491_4F6C_DD1D)
        // Fisher-Yates
        for i in stride(from: order.count - 1, to: 0, by: -1) {
            let j = Int(random.next() % UInt64(i + 1))
            order.swapAt(i, j)
        }
        return order
    }
}

/// Small fast generator with a fixed sequence on every platform.
struct SplitMix64 {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform in 0..<1.
    mutating func nextUnit() -> Double {
        Double(next() >> 11) / Double(1 << 53)
    }
}
