/// Annex B byte-stream helpers (NAL units separated by 00 00 01 / 00 00 00 01 start codes).
enum AnnexB {
    /// NAL units without start codes, as views into `buf`.
    static func nalUnits(_ buf: UnsafeRawBufferPointer) -> [UnsafeRawBufferPointer] {
        var units: [UnsafeRawBufferPointer] = []
        var start = -1
        var i = 0
        func close(at end: Int) {
            var end = end
            while end > start, buf[end - 1] == 0 { end -= 1 } // zero_byte of a 4-byte start code / trailing zeros
            if end > start { units.append(UnsafeRawBufferPointer(rebasing: buf[start..<end])) }
        }
        while i + 2 < buf.count {
            if buf[i] == 0, buf[i + 1] == 0, buf[i + 2] == 1 {
                if start >= 0 { close(at: i) }
                i += 3
                start = i
            } else {
                i += 1
            }
        }
        if start >= 0 { close(at: buf.count) }
        return units
    }

    /// True for VPS/SPS/PPS (HEVC) or SPS/PPS (H.264).
    static func isParameterSet(_ nal: UnsafeRawBufferPointer, hevc: Bool) -> Bool {
        guard let first = nal.first else { return false }
        return hevc ? (32...34).contains((first >> 1) & 0x3F) : (7...8).contains(first & 0x1F)
    }
}
