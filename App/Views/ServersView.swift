import SwiftUI

struct ServersView: View {
    @Environment(AppModel.self) private var model
    @State private var adding = false
    @State private var subscribing = false
    @State private var deleting: Server?

    var body: some View {
        @Bindable var model = model
        List(selection: Binding(get: { model.config.selectedID }, set: { model.config.selectedID = $0 })) {
            ForEach(model.config.servers) { server in
                row(server).tag(server.id)
                    .contextMenu {
                        Button("Connect") { model.connect(server.id) }
                        Button("Test") { Task { await model.test([server]) } }
                        Button("Copy Link") { copy(server.shareLink) }
                        Divider()
                        Button("Delete…", role: .destructive) { deleting = server }
                    }
            }
            .onMove { model.config.servers.move(fromOffsets: $0, toOffset: $1) }
        }
        .onDeleteCommand { deleting = model.selected }
        .overlay {
            if model.config.servers.isEmpty {
                ContentUnavailableView {
                    Label("No servers", systemImage: "server.rack")
                } description: {
                    Text("Paste an unbar:// link from your server, or add a subscription.")
                } actions: {
                    Button("Add Server") { adding = true }.buttonStyle(.borderedProminent)
                    Button("Add Subscription") { subscribing = true }
                }
            }
        }
        .toolbar {
            Button("Test All", systemImage: "gauge.with.needle") { Task { await model.test(model.config.servers) } }
                .disabled(model.config.servers.isEmpty || !model.testing.isEmpty)
            Button("Subscription", systemImage: "arrow.triangle.2.circlepath") { subscribing = true }
            Button("Add Server", systemImage: "plus") { adding = true }
        }
        .sheet(isPresented: $adding) { AddServerSheet() }
        .sheet(isPresented: $subscribing) { SubscriptionSheet() }
        .confirmationDialog("Delete \(deleting?.name ?? "")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            presenting: deleting) { server in
            Button("Delete", role: .destructive) { model.delete(server.id) }
        } message: { _ in Text("You need the server's link to add it again.") }
    }

    private func row(_ server: Server) -> some View {
        HStack(spacing: 12) {
            Text(flag(server.country)).font(.title2)
            VStack(alignment: .leading, spacing: 2) {
                Text(server.name).fontWeight(.medium)
                Text(server.zone).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if model.testing.contains(server.id) { ProgressView().controlSize(.small) } else if let ms = server.latencyMs {
                Text(ms < 0 ? "No answer" : "\(ms) ms").monospacedDigit().foregroundStyle(.secondary)
            }
            let active = model.activeID == server.id
            Button(active ? "Disconnect" : "Connect") { active ? model.disconnect() : model.connect(server.id) }
        }
        .padding(.vertical, 5)
    }
}

struct AddServerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var link = ""
    @State private var manual = false
    @State private var name = ""
    @State private var zone = ""
    @State private var key = ""

    private var result: Result<Server, Error> {
        Result { manual ? try ServerLink.make(name: name, zone: zone, pubkey: key, country: nil) : try ServerLink.parse(link) }
    }

    var body: some View {
        Form {
            Picker("Add by", selection: $manual) {
                Text("Link").tag(false)
                Text("Details").tag(true)
            }
            .pickerStyle(.segmented)
            if manual {
                TextField("Name", text: $name, prompt: Text("Optional"))
                TextField("Zone", text: $zone, prompt: Text("t.example.com"))
                TextField("Public key", text: $key, prompt: Text("44 characters, base64"))
            } else {
                TextField("Server link", text: $link, prompt: Text("unbar://"), axis: .vertical)
                    .lineLimit(3...5).multilineTextAlignment(.leading)
            }
            switch result {
            case .success(let server):
                LabeledContent("Server", value: "\(flag(server.country)) \(server.name)")
                if server.name != server.zone { LabeledContent("Zone", value: server.zone) }
            case .failure(let error) where !(manual ? zone + key : link).isEmpty:
                Label(error.localizedDescription, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            case .failure: EmptyView()
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 330)
        .navigationTitle("Add Server")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Add Server") {
                    guard case .success(let server) = result else { return }
                    model.config.selectedID = model.config.add(server)
                    dismiss()
                }
                .disabled((try? result.get()) == nil)
            }
        }
        .onAppear {
            // Offer a link that is already on the clipboard.
            if link.isEmpty, let text = NSPasteboard.general.string(forType: .string), text.lowercased().hasPrefix("unbar://") { link = text }
        }
    }
}

private struct SubscriptionSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var url = ""
    @State private var message: String?
    @State private var loading = false

    var body: some View {
        Form {
            TextField("Link", text: $url, prompt: Text("https://"))
            Text(message ?? "Updating replaces the servers this subscription added before. Servers you added yourself stay.")
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .frame(width: 460).frame(minHeight: 170)
        .navigationTitle("Subscription")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(loading ? "Updating…" : "Update") {
                    loading = true
                    Task {
                        defer { loading = false }
                        do {
                            let n = try await model.refreshSubscription(url)
                            message = "Updated. The subscription has \(count(n, "server", "servers"))."
                        } catch { message = error.localizedDescription }
                    }
                }
                .disabled(url.isEmpty || loading)
            }
        }
        .onAppear { url = model.config.subscriptionURL }
    }
}
