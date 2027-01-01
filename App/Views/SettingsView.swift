import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var openAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        @Bindable var model = model
        Form {
            Section("Startup") {
                Toggle("Open Unbar at login", isOn: $openAtLogin)
                    .onChange(of: openAtLogin) { _, on in
                        guard on != (SMAppService.mainApp.status == .enabled) else { return }
                        do { try on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() } catch {
                            model.problem = "macOS did not change the login setting: \(error.localizedDescription)"
                            openAtLogin = !on
                        }
                    }
                Toggle("Connect when Unbar opens", isOn: $model.config.connectOnLaunch)
            }
            Section("Servers") {
                Toggle(isOn: $model.config.fastest) {
                    Text("Connect to the fastest server")
                    Text("Tests every server first, which takes longer.")
                }
                Toggle(isOn: $model.config.autoSwitch) {
                    Text("Switch server when one stops answering")
                    Text("Happens after about 45 seconds of silence.")
                }
            }
            Section {
                Toggle(isOn: Binding(get: { model.config.bypassIran }, set: model.setBypassIran)) {
                    Text("Open Iranian sites directly")
                    Text("They load faster and do not use the tunnel. They see your real address.")
                }
                Toggle(isOn: $model.config.tcpMode) {
                    Text("Send DNS over TCP as well")
                    Text("Helps where UDP is throttled. Otherwise TCP is used only when UDP fails.")
                }
                Toggle("Use IPv6 when the network has it", isOn: $model.config.ipv6)
                PortField("SOCKS5 port", port: $model.config.socksPort, other: model.config.httpPort)
                PortField("HTTP port", port: $model.config.httpPort, other: model.config.socksPort)
            } header: { Text("Connection") } footer: {
                if model.needsReconnect {
                    HStack {
                        Text("Some changes apply the next time you connect.").foregroundStyle(.secondary)
                        Button("Reconnect Now") { model.connect(model.activeID) }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 500, height: 600)
    }
}

private struct PortField: View {
    let label: String
    @Binding var port: Int
    let other: Int
    @State private var text = ""
    @FocusState private var focused: Bool

    init(_ label: String, port: Binding<Int>, other: Int) { (self.label, _port, self.other) = (label, port, other) }
    // Ports below 1024 need root.
    private var valid: Int? { Int(text).flatMap { (1024...65535).contains($0) && $0 != other ? $0 : nil } }

    var body: some View {
        LabeledContent(label) {
            if !text.isEmpty && valid == nil { Text("1024 to 65535, not \(String(other))").foregroundStyle(.secondary) }
            TextField(label, text: $text).labelsHidden().multilineTextAlignment(.trailing).frame(width: 70)
                .focused($focused).onSubmit(commit)
                .onChange(of: focused) { if !focused { commit() } }
        }
        .onAppear { text = String(port) }
        .onDisappear(perform: commit)
    }

    private func commit() {
        if let valid { port = valid } else { text = String(port) }
    }
}
