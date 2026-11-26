import Foundation
import Observation
import PXCPlayKit

/// App-wide state: saved consoles and account, live discovery, and the actions on them.
@MainActor @Observable
final class AppModel {
    private(set) var store: ConsoleStore
    /// Consoles currently answering discovery, by MAC (`ConsoleHost.id`).
    private(set) var hosts: [String: ConsoleHost] = [:]
    /// Shown as an alert by the main window.
    var errorMessage: String?
    @ObservationIgnored private var discovery: Discovery?

    init() {
        store = (try? ConsoleStore.load()) ?? ConsoleStore()
        do {
            discovery = try Discovery { [weak self] found in
                Task { @MainActor in
                    self?.hosts = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                }
            }
        } catch {
            errorMessage = "Console search failed: \(error)"
        }
    }

    // MARK: Consoles

    func host(for console: RegisteredConsole) -> ConsoleHost? { hosts[console.mac] }

    /// Consoles on the network that this Mac isn't registered with yet.
    var unregisteredHosts: [ConsoleHost] {
        hosts.values.filter { h in !store.consoles.contains { $0.mac == h.id } }.sorted { $0.name < $1.name }
    }

    func console(mac: String) -> RegisteredConsole? { store.consoles.first { $0.mac == mac } }

    /// The console with its current IP: DHCP may have moved it since registration.
    func current(_ console: RegisteredConsole) -> RegisteredConsole {
        var c = console
        if let address = hosts[console.mac]?.address { c.host = address }
        return c
    }

    func register(host: String, pin: String, ps5: Bool) async throws {
        guard let account = store.accountID else { throw AppError.noAccount }
        let console = try await Registration.register(host: host, accountID: account, pin: pin, ps5: ps5)
        store.upsert(console)
        try store.save()
    }

    func remove(_ console: RegisteredConsole) {
        store.consoles.removeAll { $0.mac == console.mac }
        save()
    }

    func setAccountID(_ base64: String) throws {
        let trimmed = base64.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Data(base64Encoded: trimmed)?.count == 8 else { throw AppError.invalidAccount }
        store.accountID = trimmed
        try store.save()
    }

    func wake(_ console: RegisteredConsole) throws {
        let c = current(console)
        try Discovery.wake(host: c.host, registKey: c.wakeCredential, ps5: c.isPS5)
    }

    /// Wakes the console if it's resting and waits until it's ready to stream (up to 40 s).
    func prepareToPlay(_ console: RegisteredConsole) async throws {
        if hosts[console.mac]?.state == .ready { return }
        try wake(console)
        for _ in 0..<80 {
            try await Task.sleep(for: .milliseconds(500))
            if hosts[console.mac]?.state == .ready { return }
        }
        throw AppError.wakeTimeout
    }

    private func save() {
        do { try store.save() } catch { errorMessage = "Couldn't save: \(error)" }
    }
}

enum AppError: LocalizedError {
    case noAccount, invalidAccount, wakeTimeout

    var errorDescription: String? {
        switch self {
        case .noAccount: "Add your PSN account ID first."
        case .invalidAccount: "The account ID must be the base64 of 8 bytes, e.g. AbCdEfGhIjk="
        case .wakeTimeout: "The console didn't wake up. Check that it's in rest mode and connected to the network."
        }
    }
}
