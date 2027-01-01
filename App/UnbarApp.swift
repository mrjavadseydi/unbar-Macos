import SwiftUI

@main struct UnbarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private var model: AppModel { delegate.model }

    var body: some Scene {
        Window("Unbar", id: "main") {
            MainView().environment(model)
                .onOpenURL { model.incomingLink = $0.absoluteString }
        }
        .defaultSize(width: 880, height: 760)
        .commands {
            CommandMenu("Connection") {
                Button(model.isOn ? "Disconnect" : "Connect") { model.toggle() }
                    .keyboardShortcut("k").disabled(model.config.servers.isEmpty)
                Button("Test All Servers") { Task { await model.test(model.config.servers) } }
                    .keyboardShortcut("t").disabled(model.config.servers.isEmpty)
            }
        }
        Settings { SettingsView().environment(model) }
        MenuBarExtra {
            MenuBarItems().environment(model)
        } label: {
            Image(nsImage: GateIcon.image(open: model.phase == .connected))
                .accessibilityLabel("Unbar, \(model.phase.title)")
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationWillFinishLaunching(_ notification: Notification) {
        signal(SIGPIPE, SIG_IGN) // writing to a helper that just died must not kill the app
    }

    /// Closing the window keeps the connection and the menu bar item.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await model.shutdown()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

private struct MenuBarItems: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(model.headline)
        Button(model.isOn ? "Disconnect" : "Connect") { model.toggle() }.disabled(model.config.servers.isEmpty)
        Divider()
        if !model.config.servers.isEmpty {
            Menu("Server") {
                ForEach(model.config.servers) { server in
                    Toggle(server.name, isOn: Binding(
                        get: { server.id == (model.activeID ?? model.selected?.id) },
                        set: { _ in model.isOn ? model.connect(server.id) : (model.config.selectedID = server.id) }))
                }
            }
        }
        Toggle("Use for the Whole Mac", isOn: Binding(get: { model.config.systemProxy }, set: model.setSystemProxy))
        Divider()
        Button("Open Unbar") {
            openWindow(id: "main")
            NSApp.activate()
        }
        SettingsLink()
        Button("Quit Unbar") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

extension Phase {
    var title: String {
        switch self {
        case .off: "Not connected"
        case .connecting: "Connecting"
        case .connected: "Connected"
        case .notAnswering: "Server not answering"
        case .blocked: "Cannot reach the server"
        }
    }
}

extension AppModel {
    var headline: String {
        if let busy { return busy }
        if !networkUp && isOn { return "Waiting for a network" }
        if phase == .connected, let active { return "Connected to \(active.name)" }
        return phase.title
    }

    /// One line under the headline: what it means, or what to do about it.
    var detail: String {
        switch phase {
        case .off: config.servers.isEmpty ? "Add a server to get started." : "Your traffic is not going through Unbar."
        case .connecting: "Looking for DNS resolvers that reach your server."
        case .connected where !config.systemProxy: "Apps you point at the local proxy go through the tunnel."
        case .connected: proxyOn ? "Apps that follow the Mac's proxy settings go through the tunnel." : "Switching the Mac's proxy on."
        case .notAnswering: "Traffic is held until the server answers again. Unbar retries by itself."
        case .blocked: "No resolver reached the server. Try a resolver scan or another server."
        }
    }
}
