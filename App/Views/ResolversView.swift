import SwiftUI
import UniformTypeIdentifiers

struct ResolversView: View {
    @Environment(AppModel.self) private var model
    @State private var editing = false
    @State private var order = [KeyPathComparator(\ResolverMetric.quality, order: .reverse)]

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Picker("Source", selection: $model.config.resolverSource) {
                        Text("Built-in list").tag(ResolverSource.builtin)
                        Text("My list").tag(ResolverSource.custom)
                        Text("This network's DNS").tag(ResolverSource.network)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize().disabled(model.scan.running)
                    if model.config.resolverSource == .custom {
                        Button("Edit List…") { editing = true }.disabled(model.scan.running)
                    }
                    Spacer()
                    if model.needsReconnect { Button("Reconnect to Apply") { model.connect(model.activeID) } }
                }
                Text(explanation).foregroundStyle(.secondary)
            }
            scanPanel
            Divider()
            if model.status.resolverMetrics.isEmpty { savedList } else { liveTable }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sheet(isPresented: $editing) { ResolverListSheet() }
    }

    private var explanation: String {
        switch model.config.resolverSource {
        case .builtin: "About 2,500 resolvers known to work in Iran. Unbar keeps looking for better ones while connected."
        case .custom: model.config.customResolvers.isEmpty ? "Your list is empty. Add addresses or import a text file."
            : "Only your own list is used: \(count(model.config.customResolvers.count, "entry", "entries"))."
        case .network: networkDNS().isEmpty ? "This network gives no DNS servers." : "Only \(networkDNS().joined(separator: ", ")) is used."
        }
    }

    @ViewBuilder private var scanPanel: some View {
        let scan = model.scan
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                if scan.running {
                    Text(["Starting", "Step 1 of 3: finding resolvers that answer", "Step 2 of 3: checking them against your server",
                          "Step 3 of 3: ranking the best"][min(max(scan.stage, 0), 3)]).fontWeight(.medium)
                    if scan.stage == 1 && scan.total > 0 {
                        ProgressView(value: Double(min(scan.tested, scan.total)), total: Double(scan.total))
                    } else { ProgressView().progressViewStyle(.linear) }
                    Text("\(scan.tested) of \(scan.total) tested, \(scan.respondingResolvers) answered, \(scan.scanVerifiedCount) reach your server")
                        .monospacedDigit().foregroundStyle(.secondary)
                } else {
                    Text("Find the best resolvers").fontWeight(.medium)
                    Text(scan.done ? (scan.verified.isEmpty ? "No resolver reached your server. Try another source or server."
                            : "Scan finished. The best \(min(scan.verified.count, Config.poolSize)) are saved for the next connection.")
                        : "A scan tests the whole list and saves the best \(Config.poolSize), so connecting is faster.")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if scan.running { Button("Stop") { model.stopScan() } } else {
                Button("Scan") { model.startScan() }.buttonStyle(.borderedProminent).disabled(model.selected == nil)
                    .help(model.selected == nil ? "Add a server first: a scan checks resolvers against it." : "")
            }
        }
    }

    private var liveTable: some View {
        Table(model.status.resolverMetrics.sorted(using: order), sortOrder: $order) {
            TableColumn("Resolver", value: \.addr) { m in
                HStack(spacing: 6) {
                    Image(systemName: m.healthy ? "checkmark.circle.fill" : "pause.circle")
                        .foregroundStyle(m.healthy ? Color.unbarBlue : .secondary)
                        .accessibilityLabel(m.healthy ? "Working" : "Resting")
                    Text(m.addr.hasSuffix(":53") ? String(m.addr.dropLast(3)) : m.addr).monospacedDigit()
                }
            }
            .width(min: 140, ideal: 180)
            TableColumn("Quality", value: \.quality) { Text("\(Int($0.quality))%").monospacedDigit() }.width(60)
            TableColumn("Delay", value: \.effectiveRttMs) { Text("\(Int($0.effectiveRttMs)) ms").monospacedDigit() }.width(70)
            TableColumn("Loss", value: \.lossSort) { Text($0.loss.map { "\(Int(($0 * 100).rounded()))%" } ?? "–").monospacedDigit() }.width(50)
            TableColumn("Answer size", value: \.answerLimit) { Text("\($0.answerLimit) B").monospacedDigit() }.width(80)
            TableColumn("Share of data", value: \.dataShare) { Text("\(Int(($0.dataShare * 100).rounded()))%").monospacedDigit() }.width(90)
        }
    }

    @ViewBuilder private var savedList: some View {
        let pool = model.config.pool(network: networkDNS())
        if pool.isEmpty {
            ContentUnavailableView("No saved resolvers", systemImage: "point.3.connected.trianglepath.dotted",
                                   description: Text("Connect or run a scan, and the ones that work are kept here."))
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("Saved for the next connection, best first").fontWeight(.medium)
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), alignment: .leading)], alignment: .leading, spacing: 8) {
                        ForEach(pool, id: \.self) { Text($0).monospacedDigit().textSelection(.enabled) }
                    }
                }
            }
        }
    }
}

private struct ResolverListSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var importing = false
    @State private var problem: String?

    var body: some View {
        let parsed = ResolverList.parse(text)
        VStack(alignment: .leading, spacing: 12) {
            Text("IP addresses, with a port if it is not 53, or ranges such as 5.200.14.0/24. Separate them with spaces, commas or new lines.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $text).font(.body.monospaced()).frame(minHeight: 220).border(.separator)
            Text(problem ?? summary(parsed)).foregroundStyle(.secondary)
        }
        .padding(20).frame(width: 480)
        .navigationTitle("My Resolver List")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem { Button("Import File…") { importing = true } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save List") {
                    model.setCustomResolvers(parsed.valid)
                    dismiss()
                }
                .disabled(parsed.valid.isEmpty && !text.isEmpty)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .commaSeparatedText]) { result in
            do {
                let url = try result.get()
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= 1 << 20 else { throw Problem("That file is larger than 1 MB.") }
                text = try String(contentsOf: url, encoding: .utf8)
                problem = nil
            } catch { problem = error.localizedDescription }
        }
        .onAppear { text = model.config.customResolvers.joined(separator: "\n") }
    }

    private func summary(_ r: (valid: [String], invalid: [String])) -> String {
        r.invalid.isEmpty ? count(r.valid.count, "entry", "entries") : "\(count(r.valid.count, "entry", "entries")). Skipping \(r.invalid.count) that are not addresses, such as \(r.invalid[0].prefix(40))"
    }
}
