internal import CChiaki

/// Owns a ChiakiLog at a stable address (libchiaki keeps the pointer).
final class ChiakiLogger: @unchecked Sendable {
    let ptr = UnsafeMutablePointer<ChiakiLog>.allocate(capacity: 1)

    init(verbose: Bool = false) {
        let mask = CHIAKI_LOG_ERROR.rawValue | CHIAKI_LOG_WARNING.rawValue | CHIAKI_LOG_INFO.rawValue
            | (verbose ? CHIAKI_LOG_VERBOSE.rawValue | CHIAKI_LOG_DEBUG.rawValue : 0)
        chiaki_log_init(ptr, mask, chiaki_log_cb_print, nil)
    }

    deinit { ptr.deallocate() }
}

struct ChiakiError: Error, CustomStringConvertible {
    let code: ChiakiErrorCode
    var description: String { String(cString: chiaki_error_string(code)) }

    static func check(_ code: ChiakiErrorCode) throws {
        if code != CHIAKI_ERR_SUCCESS { throw ChiakiError(code: code) }
    }
}

private let libInit: Void = { _ = chiaki_lib_init() }()
func ensureChiakiInit() { libInit }
