import Charts
import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @Binding var page: MainView.Page
    @State private var adding = false

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                hero
                if model.isOn {
                    readings
                    SpeedChart(samples: model.samples)
                }
                if !model.config.servers.isEmpty { proxies }
            }
            .padding(.horizontal, 32).padding(.vertical, 28)
            .frame(maxWidth: 720).frame(maxWidth: .infinity)
        }
        .sheet(isPresented: $adding) { AddServerSheet() }
    }

    private var hero: some View {
        VStack(spacing: 20) {
            Gate(phase: model.phase) {
                VStack(spacing: 2) {
                    Text(speed(model.samples.last?.down ?? 0))
                        .font(.system(size: 34, weight: .semibold, design: .rounded)).monospacedDigit()
                        .contentTransition(.numericText())
                    Text("coming through").foregroundStyle(.secondary)
                }
            }
            .contentShape(.rect)
            .onTapGesture { if !model.config.servers.isEmpty { model.toggle() } }
            .accessibilityHidden(true)

            VStack(spacing: 4) {
                Text(model.headline).font(.title2.weight(.semibold))
                Text(model.detail).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }

            if model.config.servers.isEmpty {
                Button("Add Server") { adding = true }.buttonStyle(.borderedProminent).controlSize(.extraLarge)
            } else {
                HStack(spacing: 12) {
                    Button { model.toggle() } label: {
                        Text(model.isOn ? (model.phase == .connecting ? "Cancel" : "Disconnect") : "Connect").frame(minWidth: 110)
                    }
                    .buttonStyle(.borderedProminent).tint(model.isOn ? .secondary : .unbarBlue)
                    .keyboardShortcut(.defaultAction)
                    Picker("Server", selection: Binding(
                        get: { model.activeID ?? model.selected?.id ?? 0 },
                        set: { model.isOn ? model.connect($0) : (model.config.selectedID = $0) })) {
                            ForEach(model.config.servers) { Text("\(flag($0.country)) \($0.name)").tag($0.id) }
                        }
                        .labelsHidden().fixedSize()
                    if model.phase == .blocked { Button("Scan Resolvers") { page = .resolvers } }
                }
                .controlSize(.extraLarge)
            }
        }
    }

    private var readings: some View {
        let s = model.status
        return HStack(alignment: .top, spacing: 20) {
            Reading("Delay", s.rttMs > 0 ? "\(s.rttMs) ms" : "–")
            Spacer(minLength: 0)
            Reading("Working resolvers", "\(s.healthyResolvers) of \(s.totalResolvers)")
            Spacer(minLength: 0)
            Reading("Data used", bytes(s.rawUp + s.rawDown))
                .help("Every DNS byte sent and received this session. This is what your internet plan counts.")
            Spacer(minLength: 0)
            Reading("Connected for", s.serverEverAuth ? duration(s.uptimeMs) : "–")
            Spacer(minLength: 0)
            Reading("Exit address", s.serverIP.isEmpty ? "–" : "\(flag(s.serverCountry)) \(s.serverIP)")
        }
    }

    private var proxies: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: Binding(get: { model.config.systemProxy }, set: model.setSystemProxy)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Use for the whole Mac").fontWeight(.medium)
                    Text("Sets the Mac's proxy while connected, then puts your own settings back.").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            Divider()
            HStack(spacing: 24) {
                ProxyAddress("SOCKS5", port: model.applied?.socksPort ?? model.config.socksPort)
                ProxyAddress("HTTP", port: model.applied?.httpPort ?? model.config.httpPort)
                Spacer()
                PortsButton()
            }
        }
    }
}

private struct Reading: View {
    let label, value: String
    init(_ label: String, _ value: String) { (self.label, self.value) = (label, value) }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.callout).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.medium)).monospacedDigit().lineLimit(1)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

private struct ProxyAddress: View {
    let kind: String, address: String
    @State private var copied = false
    init(_ kind: String, port: Int) { (self.kind, address) = (kind, "127.0.0.1:\(port)") }

    var body: some View {
        HStack(spacing: 8) {
            Text(kind).foregroundStyle(.secondary)
            Text(address).monospacedDigit().textSelection(.enabled)
            Button(copied ? "Copied" : "Copy \(kind) address", systemImage: copied ? "checkmark" : "doc.on.doc") {
                copy(address)
                copied = true
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless)
            .task(id: copied) {
                try? await Task.sleep(for: .seconds(1.5))
                copied = false
            }
        }
    }
}

struct PortsButton: View {
    @Environment(AppModel.self) private var model
    @State private var editing = false
    @State private var socks = ""
    @State private var http = ""
    @State private var problem: String?

    var body: some View {
        Button("Change Ports…") {
            (socks, http, problem) = (String(model.config.socksPort), String(model.config.httpPort), nil)
            editing = true
        }
        .popover(isPresented: $editing) {
            VStack(alignment: .leading, spacing: 14) {
                Grid(alignment: .leading, verticalSpacing: 8) {
                    field("SOCKS5 port", $socks)
                    field("HTTP port", $http)
                }
                Text(problem ?? "Apps you pointed at the old ports need the new ones too.")
                    .foregroundStyle(problem == nil ? .secondary : .primary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Use Defaults") { (socks, http) = (String(Config().socksPort), String(Config().httpPort)) }
                    Spacer()
                    Button(model.isOn ? "Save and Reconnect" : "Save", action: save)
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }
            }
            .padding(18).frame(width: 330)
        }
    }

    private func field(_ label: String, _ text: Binding<String>) -> some View {
        GridRow {
            Text(label)
            TextField(label, text: text).labelsHidden().textFieldStyle(.roundedBorder).monospacedDigit().frame(width: 90)
        }
    }

    private func save() {
        problem = model.setPorts(socks: Int(socks.trimmingCharacters(in: .whitespaces)), http: Int(http.trimmingCharacters(in: .whitespaces)))
        editing = problem != nil
    }
}

/// Download and upload over the last minute, on one shared scale.
private struct SpeedChart: View {
    let samples: [Sample]
    @State private var hovered: Date?

    private var shown: Sample? {
        guard let hovered else { return samples.last }
        return samples.min { abs($0.id.timeIntervalSince(hovered)) < abs($1.id.timeIntervalSince(hovered)) }
    }

    var body: some View {
        let end = samples.last?.id ?? .now
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 18) {
                Text("Speed").font(.headline)
                Spacer()
                key("Download", .unbarBlue, shown?.down)
                key("Upload", .unbarOrange, shown?.up)
            }
            Chart {
                ForEach(samples) { s in
                    AreaMark(x: .value("Time", s.id), y: .value("Download", s.down)).foregroundStyle(Color.unbarBlue.opacity(0.1))
                    LineMark(x: .value("Time", s.id), y: .value("Speed", s.down), series: .value("Direction", "Download"))
                        .foregroundStyle(Color.unbarBlue)
                    LineMark(x: .value("Time", s.id), y: .value("Speed", s.up), series: .value("Direction", "Upload"))
                        .foregroundStyle(Color.unbarOrange)
                }
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                if hovered != nil, let shown { RuleMark(x: .value("Time", shown.id)).foregroundStyle(.secondary.opacity(0.5)) }
            }
            .chartXScale(domain: end.addingTimeInterval(-60)...end)
            .chartYScale(domain: 0...max(10_000, samples.flatMap { [$0.down, $0.up] }.max() ?? 0) * 1.1)
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine()
                    AxisValueLabel { if let v = value.as(Double.self) { Text(speed(v)) } }
                }
            }
            .chartXSelection(value: $hovered)
            .frame(height: 130)
            .accessibilityLabel("Speed over the last minute")
        }
    }

    private func key(_ name: String, _ color: Color, _ value: Double?) -> some View {
        HStack(spacing: 6) {
            Capsule().fill(color).frame(width: 12, height: 3)
            Text(name).foregroundStyle(.secondary)
            Text(speed(value ?? 0)).monospacedDigit().frame(minWidth: 68, alignment: .trailing)
        }
        .font(.callout)
    }
}

// MARK: - Formatting

// Decimal units (1 kB = 1000 B), as Finder and Activity Monitor show them.
func bytes(_ n: UInt64) -> String { Int64(clamping: n).formatted(.byteCount(style: .file, spellsOutZero: false)) }
func speed(_ bytesPerSecond: Double) -> String {
    let n = max(0, bytesPerSecond)
    // Never "512 bytes/s": one steady unit at the low end is easier to read.
    return n < 1_000_000 ? "\((n / 1000).formatted(.number.precision(.fractionLength(n < 9_950 && n >= 50 ? 1 : 0)))) kB/s" : bytes(UInt64(n)) + "/s"
}
func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n.formatted()) \(n == 1 ? one : many)" }
func duration(_ ms: Int64) -> String {
    Duration.milliseconds(ms).formatted(.time(pattern: ms >= 3_600_000 ? .hourMinuteSecond : .minuteSecond))
}
func flag(_ country: String) -> String {
    guard country.count == 2, country.allSatisfy({ $0.isASCII && $0.isLetter }) else { return "" }
    return String(String.UnicodeScalarView(country.uppercased().unicodeScalars.compactMap { Unicode.Scalar(0x1F1A5 + $0.value) }))
}
