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
                LabeledContent {
                    PortsButton()
                } label: {
                    Text("Local proxy ports")
                    Text("SOCKS5 \(String(model.config.socksPort)), HTTP \(String(model.config.httpPort))")
                }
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
