import SwiftUI
import PXCPlayKit

/// Main window: registered consoles with live status, and consoles found on the network.
struct ConsoleListView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var registering: RegisterTarget?
    @State private var preparing: Set<String> = [] // MACs being woken up

    var body: some View {
        @Bindable var model = model
        List {
            // plain rows as section titles: system section headers stick to the top with a line under them
            SectionTitle("My Consoles")
            if model.store.consoles.isEmpty {
                Text("No registered consoles yet. Turn on your PlayStation and register it below.")
                    .foregroundStyle(.secondary)
                    .listRowSeparator(.hidden)
            }
            ForEach(model.store.consoles, id: \.mac) { console in
                ConsoleRow(console: console, host: model.host(for: console), preparing: preparing.contains(console.mac),
                           play: { play(console) },
                           wake: { run { try model.wake(console) } })
                    .contextMenu {
                        Button("Remove", role: .destructive) { model.remove(console) }
                    }
                    .listRowSeparator(.hidden)
            }

            SectionTitle("On This Network").padding(.top, 12)
            if model.unregisteredHosts.isEmpty {
                Label("Looking for consoles…", systemImage: "antenna.radiowaves.left.and.right")
                    .foregroundStyle(.secondary)
                    .listRowSeparator(.hidden)
            }
            ForEach(model.unregisteredHosts, id: \.id) { host in
                HStack {
                    StatusDot(state: host.state)
                    VStack(alignment: .leading) {
                        Text(host.name)
                        Text("\(host.isPS5 ? "PS5" : "PS4") · \(host.address)").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Register…") { registering = RegisterTarget(host: host) }
                }
                .listRowSeparator(.hidden)
            }
        }
        .environment(\.defaultMinListRowHeight, 0) // let the titles stay compact
        .toolbar {
            Button("Register by IP…", systemImage: "plus") { registering = RegisterTarget(host: nil) }
        }
        .sheet(item: $registering) { RegisterView(target: $0) }
        .alert("PXCPlay", isPresented: .constant(model.errorMessage != nil), presenting: model.errorMessage) { _ in
            Button("OK") { model.errorMessage = nil }
        } message: { Text($0) }
    }

    private func play(_ console: RegisteredConsole) {
        preparing.insert(console.mac)
        Task {
            defer { preparing.remove(console.mac) }
            do {
                try await model.prepareToPlay(console)
                openWindow(id: "stream", value: console.mac)
            } catch {
                model.errorMessage = error.localizedDescription
            }
        }
    }

    private func run(_ action: () throws -> Void) {
        do { try action() } catch { model.errorMessage = error.localizedDescription }
    }
}

private struct SectionTitle: View {
    let title: LocalizedStringKey
    init(_ title: LocalizedStringKey) { self.title = title }

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .listRowSeparator(.hidden)
    }
}

struct RegisterTarget: Identifiable {
    let id = UUID()
    let host: ConsoleHost?
}

private struct ConsoleRow: View {
    let console: RegisteredConsole
    let host: ConsoleHost?
    let preparing: Bool
    let play: () -> Void
    let wake: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            StatusDot(state: host?.state)
            VStack(alignment: .leading, spacing: 2) {
                Text(console.nickname).font(.headline)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if preparing {
                ProgressView().controlSize(.small)
                Text(host?.state == .ready ? "Connecting…" : "Waking up…").font(.caption).foregroundStyle(.secondary)
            } else {
                if host?.state == .standby {
                    Button("Wake", action: wake)
                }
                Button("Play", action: play)
                    .buttonStyle(.borderedProminent)
                    .disabled(host == nil) // offline: nothing to wake or connect to
            }
        }
        .padding(.vertical, 4)
    }

    private var subtitle: String {
        let kind = console.isPS5 ? "PS5" : "PS4"
        guard let host else { return "\(kind) · offline" }
        let state = host.state == .ready ? "on" : host.state == .standby ? "rest mode" : "unknown"
        let app = host.runningApp.map { " · \($0)" } ?? ""
        return "\(kind) · \(host.address) · \(state)\(app)"
    }
}

private struct StatusDot: View {
    let state: ConsoleHost.State?

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 10, height: 10)
            .accessibilityLabel(label)
    }

    private var color: Color {
        switch state {
        case .ready: .green
        case .standby: .orange
        default: .gray
        }
    }

    private var label: String {
        switch state {
        case .ready: "On"
        case .standby: "Rest mode"
        default: "Offline"
        }
    }
}
