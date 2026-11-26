import Foundation
import Testing
@testable import PXCPlayKit

@Suite struct RegistrationInputTests {
    @Test func accountIDMustBeEightBytes() throws {
        #expect(try Registration.parseAccountID("AQIDBAUGBwg=") == [1, 2, 3, 4, 5, 6, 7, 8])
        #expect(throws: RegistrationError.self) { try Registration.parseAccountID("AQID") }
        #expect(throws: RegistrationError.self) { try Registration.parseAccountID("not base64!") }
    }

    @Test func pinMustBeEightDigits() throws {
        #expect(try Registration.parsePIN("01234567") == 1_234_567)
        for bad in ["1234567", "123456789", "1234abcd", "١٢٣٤٥٦٧٨", "-1234567"] {
            #expect(throws: RegistrationError.self) { try Registration.parsePIN(bad) }
        }
    }
}

@Suite struct ConsoleStoreTests {
    let console = RegisteredConsole(
        nickname: "PS5-050", host: "192.168.1.12", mac: "90474811AF6E", target: 1_000_100,
        registKey: Data("1a2b3c4d".utf8) + Data(count: 8), rpKeyType: 0, rpKey: Data(count: 16))

    @Test func wakeCredentialStopsAtPadding() {
        #expect(console.wakeCredential == "1a2b3c4d")
        #expect(console.isPS5)
    }

    @Test func roundTripIsPrivateAndUpsertsByMAC() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "pxcplay-\(UUID())/consoles.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        var store = ConsoleStore(accountID: "AQIDBAUGBwg=")
        store.upsert(console)
        var moved = console
        moved.host = "192.168.1.40"
        store.upsert(moved)
        try store.save(to: url)

        let loaded = try ConsoleStore.load(from: url)
        #expect(loaded == store)
        #expect(loaded.consoles.count == 1)
        #expect(loaded.console(matching: "ps5-050")?.host == "192.168.1.40")
        #expect(loaded.console(matching: "90474811af6e") != nil)
        let perms = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(perms == 0o600)
    }
}
