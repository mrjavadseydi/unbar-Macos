import SwiftUI

struct MainView: View {
    enum Page: String, CaseIterable, Identifiable {
        case home = "Home", servers = "Servers", resolvers = "Resolvers", logs = "Logs"
        var id: Self { self }
        var icon: String {
            switch self {
            case .home: "house"
            case .servers: "server.rack"
            case .resolvers: "point.3.connected.trianglepath.dotted"
            case .logs: "text.alignleft"
            }
        }
    }

    @Environment(AppModel.self) private var model
    @AppStorage("page") private var page = Page.home

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(Page.allCases, selection: Binding(get: { page }, set: { page = $0 ?? .home })) {
                Label($0.rawValue, systemImage: $0.icon)
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 180, max: 240)
        } detail: {
            VStack(spacing: 0) {
                if let problem = model.problem { ProblemBar(text: problem) { model.problem = nil } }
                switch page {
                case .home: HomeView(page: $page)
                case .servers: ServersView()
                case .resolvers: ResolversView()
                case .logs: LogsView()
                }
            }
            .navigationTitle(page.rawValue)
        }
        .frame(minWidth: 740, minHeight: 540)
        .sheet(item: Binding(get: { model.incomingLink.map(IncomingLink.init) }, set: { model.incomingLink = $0?.id })) {
            AddServerSheet(link: $0.id)
        }
    }

    private struct IncomingLink: Identifiable { let id: String }
}

private struct ProblemBar: View {
    let text: String
    let dismiss: () -> Void
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            Button("Dismiss", systemImage: "xmark", action: dismiss).labelStyle(.iconOnly).buttonStyle(.borderless)
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
        .background(.orange.opacity(0.12))
    }
}

struct LogsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let text = model.logs.joined(separator: "\n")
        ScrollView {
            Text(text).font(.caption.monospaced()).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).padding(16)
        }
        .defaultScrollAnchor(.bottom)
        .overlay {
            if model.logs.isEmpty {
                ContentUnavailableView("No log yet", systemImage: "text.alignleft",
                                       description: Text("Connection events appear here. Site addresses are never logged."))
            }
        }
        .toolbar {
            Button("Copy Log", systemImage: "doc.on.doc") { copy(text) }.disabled(model.logs.isEmpty)
        }
    }
}

func copy(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}
