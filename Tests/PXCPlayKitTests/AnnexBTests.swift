import Testing
@testable import PXCPlayKit

@Suite struct AnnexBTests {
    func split(_ bytes: [UInt8]) -> [[UInt8]] {
        bytes.withUnsafeBytes { AnnexB.nalUnits($0).map { [UInt8]($0) } }
    }

    @Test func splitsThreeAndFourByteStartCodes() {
        let stream: [UInt8] = [0, 0, 0, 1, 0x40, 0x01, 0xAA,   // HEVC VPS, 4-byte start code
                               0, 0, 1, 0x42, 0x01, 0xBB,      // SPS, 3-byte start code
                               0, 0, 0, 1, 0x26, 0x01, 0xCC]   // IDR slice
        #expect(split(stream) == [[0x40, 0x01, 0xAA], [0x42, 0x01, 0xBB], [0x26, 0x01, 0xCC]])
    }

    @Test func ignoresGarbageBeforeFirstStartCodeAndEmptyUnits() {
        #expect(split([9, 9, 0, 0, 1, 0x65, 1, 0, 0, 1, 0, 0, 1, 0x41]) == [[0x65, 1], [0x41]])
        #expect(split([]) == [])
        #expect(split([0, 0, 1]) == [])
    }

    @Test func recognisesParameterSets() {
        func isParam(_ header: UInt8, hevc: Bool) -> Bool {
            [header, 1].withUnsafeBytes { AnnexB.isParameterSet($0, hevc: hevc) }
        }
        #expect(isParam(0x40, hevc: true))  // VPS (32)
        #expect(isParam(0x42, hevc: true))  // SPS (33)
        #expect(isParam(0x44, hevc: true))  // PPS (34)
        #expect(!isParam(0x26, hevc: true)) // IDR_W_RADL (19)
        #expect(isParam(0x67, hevc: false)) // H.264 SPS (7)
        #expect(isParam(0x68, hevc: false)) // H.264 PPS (8)
        #expect(!isParam(0x65, hevc: false)) // H.264 IDR (5)
    }
}
