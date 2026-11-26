/// A DualSense adaptive-trigger effect, decoded from the raw effect bytes the PS5 sends
/// (the same 11-byte format the controller takes over HID), in the terms GameController offers.
///
/// Positions and strengths are 0…1; the trigger's travel is split into 10 zones.
public enum TriggerEffect: Equatable, Sendable {
    case off
    /// Resistance per zone (0 = free).
    case feedback(strengths: [Float])
    /// Resistance between two positions that "breaks" past the end, like a gun trigger.
    case weapon(start: Float, end: Float, strength: Float)
    /// Vibration amplitude per zone, at a frequency (0…1 of the controller's range).
    case vibration(amplitudes: [Float], frequency: Float)

    static let zones = 10

    /// - Parameters:
    ///   - type: effect id (first byte).
    ///   - data: the 10 parameter bytes that follow it.
    public init(type: UInt8, data: [UInt8]) {
        let d = data + [UInt8](repeating: 0, count: max(0, 10 - data.count))
        func u16(_ i: Int) -> Int { Int(d[i]) | Int(d[i + 1]) << 8 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        /// 3 bits per zone, stored as level − 1, only for zones whose bit is set in `active`.
        func zoneLevels(active: Int, packed: Int) -> [Float] {
            (0..<Self.zones).map { z in active & (1 << z) == 0 ? 0 : Float((packed >> (3 * z)) & 7 + 1) / 8 }
        }
        func fromPosition(_ byte: UInt8, value: Float) -> [Float] { // legacy effects: from a position to the end
            let first = Int(Float(byte) / 255 * Float(Self.zones - 1))
            return (0..<Self.zones).map { $0 >= first ? value : 0 }
        }

        switch type {
        case 0x21: // feedback
            self = .feedback(strengths: zoneLevels(active: u16(0), packed: u32(2)))
        case 0x25: // weapon: the start and end zones are the set bits
            let zones = u16(0)
            guard zones != 0 else { self = .off; return }
            let start = zones.trailingZeroBitCount, end = Int.bitWidth - 1 - zones.leadingZeroBitCount
            self = .weapon(start: Float(start) / 9, end: Float(end) / 9, strength: Float(d[2] & 7 + 1) / 8)
        case 0x26: // vibration
            self = .vibration(amplitudes: zoneLevels(active: u16(0), packed: u32(2)), frequency: Float(d[8]) / 255)
        case 0x01: // legacy feedback: position, strength
            self = .feedback(strengths: fromPosition(d[0], value: Float(d[1]) / 255))
        case 0x02: // legacy weapon: start, end, strength
            self = .weapon(start: Float(d[0]) / 255, end: Float(d[1]) / 255, strength: Float(d[2]) / 255)
        case 0x06: // legacy vibration: frequency, amplitude, position
            self = .vibration(amplitudes: fromPosition(d[2], value: Float(d[1]) / 255), frequency: Float(d[0]) / 255)
        default:
            // shortcut: bow (0x22), galloping (0x23) and machine (0x27) aren't in GameController's modes; map them
            // to the nearest mode if a game turns out to rely on them
            self = .off
        }
    }
}
