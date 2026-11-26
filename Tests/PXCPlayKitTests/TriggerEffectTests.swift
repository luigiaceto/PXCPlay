import Testing
@testable import PXCPlayKit

@Suite struct TriggerEffectTests {
    @Test func offAndUnknown() {
        #expect(TriggerEffect(type: 0x05, data: []) == .off)
        #expect(TriggerEffect(type: 0x22, data: [1, 2, 3]) == .off)
        #expect(TriggerEffect(type: 0x25, data: [0, 0, 7]) == .off) // weapon without zones
    }

    @Test func feedbackZones() {
        // zones 3…9 active, each at level 8 (stored as 7)
        let active = 0b11_1111_1000
        var packed = 0
        for z in 3..<10 { packed |= 7 << (3 * z) }
        let data: [UInt8] = [UInt8(active & 0xFF), UInt8(active >> 8),
                             UInt8(packed & 0xFF), UInt8(packed >> 8 & 0xFF), UInt8(packed >> 16 & 0xFF), UInt8(packed >> 24 & 0xFF)]
        #expect(TriggerEffect(type: 0x21, data: data) == .feedback(strengths: [0, 0, 0, 1, 1, 1, 1, 1, 1, 1]))
    }

    @Test func weaponFromStartAndEndBits() {
        let zones = (1 << 2) | (1 << 6)
        let effect = TriggerEffect(type: 0x25, data: [UInt8(zones), 0, 3])
        #expect(effect == .weapon(start: 2.0 / 9, end: 6.0 / 9, strength: 0.5))
    }

    @Test func vibrationZonesAndFrequency() {
        let active = 1 << 9, packed = 3 << 27 // last zone, level 4
        let data: [UInt8] = [0, UInt8(active >> 8), 0, 0, 0, UInt8(packed >> 24), 0, 0, 255]
        #expect(TriggerEffect(type: 0x26, data: data) == .vibration(amplitudes: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0.5], frequency: 1))
    }

    @Test func legacyEffects() {
        #expect(TriggerEffect(type: 0x01, data: [255, 255]) == .feedback(strengths: [0, 0, 0, 0, 0, 0, 0, 0, 0, 1]))
        #expect(TriggerEffect(type: 0x02, data: [0, 255, 255]) == .weapon(start: 0, end: 1, strength: 1))
    }
}
