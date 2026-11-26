internal import CChiaki
import Foundation

/// Credentials a console hands out at registration; needed for wake-up and streaming.
public struct RegisteredConsole: Codable, Sendable, Hashable {
    public var nickname: String
    public var host: String
    /// Uppercase hex, same format as `ConsoleHost.id` from discovery.
    public var mac: String
    public var target: UInt32
    public var registKey: Data
    public var rpKeyType: UInt32
    public var rpKey: Data

    public var isPS5: Bool { target >= CHIAKI_TARGET_PS5_UNKNOWN.rawValue }
    /// The regist key as the ASCII hex string the wake-up packet expects.
    public var wakeCredential: String { String(decoding: registKey.prefix { $0 != 0 }, as: UTF8.self) }
}

public enum RegistrationError: Error, CustomStringConvertible {
    case invalidAccountID, invalidPIN, failed

    public var description: String {
        switch self {
        case .invalidAccountID: "account ID must be the base64 of 8 bytes (e.g. AbCdEfGhIjk=)"
        case .invalidPIN: "PIN must be the 8 digits shown on the console"
        case .failed: "registration failed (wrong PIN, expired PIN or console not reachable)"
        }
    }
}

public enum Registration {
    static func parseAccountID(_ base64: String) throws -> [UInt8] {
        guard let d = Data(base64Encoded: base64), d.count == Int(CHIAKI_PSN_ACCOUNT_ID_SIZE) else {
            throw RegistrationError.invalidAccountID
        }
        return [UInt8](d)
    }

    static func parsePIN(_ pin: String) throws -> UInt32 {
        guard pin.count == 8, pin.allSatisfy(\.isASCII), pin.allSatisfy(\.isNumber), let v = UInt32(pin) else {
            throw RegistrationError.invalidPIN
        }
        return v
    }

    /// Registers this Mac with the console at `host`. The console must be on (not in rest mode)
    /// and showing the pairing PIN under Settings → System → Remote Play → Link Device.
    public static func register(host: String, accountID: String, pin: String, ps5: Bool = true) async throws -> RegisteredConsole {
        ensureChiakiInit()
        let account = try parseAccountID(accountID)
        let pinValue = try parsePIN(pin)

        let logger = ChiakiLogger()
        let regist = UnsafeMutablePointer<ChiakiRegist>.allocate(capacity: 1)
        defer { regist.deallocate() }
        let box = Box(host: host)

        var info = ChiakiRegistInfo()
        info.target = ps5 ? CHIAKI_TARGET_PS5_1 : CHIAKI_TARGET_PS4_10
        info.pin = pinValue
        withUnsafeMutableBytes(of: &info.psn_account_id) { $0.copyBytes(from: account) }

        // shortcut: Task cancellation doesn't call chiaki_regist_stop; add it when the app gets a Cancel button
        let result = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<RegisteredConsole, Error>) in
            box.cont = cont
            let err = host.withCString { h in // libchiaki strdup's host
                info.host = h
                return chiaki_regist_start(regist, logger.ptr, &info, { event, user in
                    let box = Unmanaged<Box>.fromOpaque(user!).takeUnretainedValue()
                    let e = event!.pointee
                    switch e.type {
                    case CHIAKI_REGIST_EVENT_TYPE_FINISHED_SUCCESS:
                        box.cont?.resume(returning: RegisteredConsole(e.registered_host!.pointee, host: box.host))
                    case CHIAKI_REGIST_EVENT_TYPE_FINISHED_CANCELED:
                        box.cont?.resume(throwing: ChiakiError(code: CHIAKI_ERR_CANCELED))
                    default:
                        box.cont?.resume(throwing: RegistrationError.failed)
                    }
                    box.cont = nil
                }, Unmanaged.passUnretained(box).toOpaque())
            }
            if err != CHIAKI_ERR_SUCCESS { // no thread was started, so no callback will come
                box.cont = nil
                box.started = false
                cont.resume(throwing: ChiakiError(code: err))
            }
        }
        if box.started { chiaki_regist_fini(regist) } // joins the regist thread, which has already called back
        withExtendedLifetime(logger) {}
        return result
    }

    private final class Box: @unchecked Sendable {
        let host: String
        var cont: CheckedContinuation<RegisteredConsole, Error>?
        var started = true
        init(host: String) { self.host = host }
    }
}

extension RegisteredConsole {
    init(_ h: ChiakiRegisteredHost, host: String) {
        func bytes<T>(_ t: T) -> Data { withUnsafeBytes(of: t) { Data($0) } }
        func string<T>(_ t: T) -> String { String(decoding: bytes(t).prefix { $0 != 0 }, as: UTF8.self) }
        nickname = string(h.server_nickname)
        self.host = host
        mac = bytes(h.server_mac).map { String(format: "%02X", $0) }.joined()
        target = h.target.rawValue
        registKey = bytes(h.rp_regist_key)
        rpKeyType = h.rp_key_type
        rpKey = bytes(h.rp_key)
    }
}
