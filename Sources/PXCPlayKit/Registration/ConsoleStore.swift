import Foundation

/// Local, per-user storage for the PSN account ID and registered consoles.
/// shortcut: plain JSON with 0600 permissions; move the keys to the Keychain when the signed app exists.
public struct ConsoleStore: Codable, Sendable, Equatable {
    public var accountID: String?
    public var consoles: [RegisteredConsole] = []

    public init(accountID: String? = nil, consoles: [RegisteredConsole] = []) {
        self.accountID = accountID
        self.consoles = consoles
    }

    public static let defaultURL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appending(path: "PXCPlay/consoles.json")

    public static func load(from url: URL = defaultURL) throws -> ConsoleStore {
        guard FileManager.default.fileExists(atPath: url.path) else { return ConsoleStore() }
        return try JSONDecoder().decode(ConsoleStore.self, from: Data(contentsOf: url))
    }

    public func save(to url: URL = defaultURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(self).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Adds or replaces the console with the same MAC.
    public mutating func upsert(_ console: RegisteredConsole) {
        consoles.removeAll { $0.mac == console.mac }
        consoles.append(console)
    }

    /// Finds a console by IP, nickname or MAC (case-insensitive).
    public func console(matching key: String) -> RegisteredConsole? {
        consoles.first { [$0.host, $0.nickname, $0.mac].contains { $0.caseInsensitiveCompare(key) == .orderedSame } }
    }
}
