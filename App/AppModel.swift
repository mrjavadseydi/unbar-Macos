import AppKit
import Network
import Observation

/// One point of the speed chart, in bytes per second.
nonisolated struct Sample: Identifiable, Equatable { let id: Date; let down, up: Double }

@Observable final class AppModel {
    private(set) var phase = Phase.off
    private(set) var status = CoreStatus()
    private(set) var samples: [Sample] = []
    private(set) var scan = ScanStatus()
    private(set) var logs: [String] = []
    private(set) var testing: Set<Int64> = []
    private(set) var busy: String?          // what a longer step is doing right now
    private(set) var activeID: Int64?       // may differ from the selection after a failover
    private(set) var proxyOn = false
    private(set) var networkUp = true
    private(set) var applied: Config?       // the settings the live connection was started with
    var problem: String?
    var incomingLink: String?               // from an unbar:// URL; the add sheet confirms it
    var config: Config { didSet { if config != oldValue { save() } } }

    @ObservationIgnored private let core = Core()
    @ObservationIgnored private let proxy: SystemProxy
    @ObservationIgnored private let directory: URL
    @ObservationIgnored private var wanted = false
    @ObservationIgnored private var transition: Task<Void, Never>?
    @ObservationIgnored private var poll: Task<Void, Never>?
    @ObservationIgnored private var scanPoll: Task<Void, Never>?
    @ObservationIgnored private var recheck: Task<Void, Never>?
    @ObservationIgnored private var lastCounters: (at: ContinuousClock.Instant, down: UInt64, up: UInt64)?
    @ObservationIgnored private var lastFailoverCheck = ContinuousClock.now
    @ObservationIgnored private var crashes = 0
    @ObservationIgnored private var windowVisible = true
    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private var lastPath: NWPath?

    init() {
        directory = URL.applicationSupportDirectory.appending(path: "Unbar")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        proxy = SystemProxy(directory: directory)
        config = Config()
        loadConfig()

        core.onLog = { [weak self] in self?.log($0) }
        core.onCrash = { [weak self] in self?.coreCrashed() }
        // A crash or force quit leaves macOS pointing at a dead proxy: undo that first.
        Task {
            await restoreProxy()
            if config.connectOnLaunch && !config.servers.isEmpty { connect() }
        }
        observeSystem()
    }

    // MARK: Settings file

    private var configFile: URL { directory.appending(path: "config.json") }

    private func loadConfig() {
        guard let data = try? Data(contentsOf: configFile) else { return }
        do { config = try Config.load(data) } catch {
            // Keep the unreadable file instead of overwriting someone's servers.
            let backup = directory.appending(path: "config-unreadable-\(Int(Date.now.timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: configFile, to: backup)
            problem = "Your settings could not be read, so Unbar started fresh. The old file is kept as \(backup.lastPathComponent)."
        }
    }

    private func save() {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(config).write(to: configFile, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: configFile.path)
        } catch { problem = "Settings could not be saved: \(error.localizedDescription)" }
    }

    func log(_ line: String) {
        logs.append(line)
        if logs.count > 1200 { logs.removeFirst(200) }
    }

    // MARK: Connect and disconnect

    var selected: Server? { config.servers.first { $0.id == config.selectedID } ?? config.servers.first }
    var active: Server? { config.servers.first { $0.id == activeID } }
    var isOn: Bool { phase != .off }

    /// Connection settings changed since this connection started.
    var needsReconnect: Bool {
        guard isOn, let applied else { return false }
        return applied.socksPort != config.socksPort || applied.httpPort != config.httpPort
            || applied.tcpMode != config.tcpMode || applied.ipv6 != config.ipv6
            || applied.resolverSource != config.resolverSource || applied.customResolvers != config.customResolvers
    }

    func toggle() { isOn ? disconnect() : connect() }

    func connect(_ id: Int64? = nil) {
        if let id { config.selectedID = id }
        guard selected != nil else { return }
        wanted = true
        problem = nil
        phase = .connecting
        enqueue { await $0.open(manual: true) }
    }

    func disconnect() {
        wanted = false
        phase = .off
        enqueue { await $0.close() }
    }

    /// Transitions run strictly one after another; a new one cancels the
    /// waiting parts of the one before it.
    private func enqueue(_ step: @escaping (AppModel) async -> Void) {
        let previous = transition
        previous?.cancel()
        transition = Task {
            await previous?.value
            if !Task.isCancelled { await step(self) }
        }
    }

    private func open(manual: Bool, target: Int64? = nil) async {
        phase = .connecting
        defer { busy = nil }
        do {
            try await core.ensureRunning()
            try await core.post("/v1/disconnect") // frees the slot; does nothing when idle
            resetReadings()
            guard var server = config.servers.first(where: { $0.id == target }) ?? selected else { return disconnect() }
            if manual && config.fastest && config.servers.count > 1 {
                busy = "Finding the fastest server"
                await test(config.servers)
                try Task.checkCancellation()
                let reachable = config.servers.filter { ($0.latencyMs ?? -1) >= 0 }
                guard let best = reachable.min(by: { $0.latencyMs! < $1.latencyMs! }) else {
                    throw Problem("No server answered. Check your internet connection or scan resolvers.")
                }
                server = best
            }
            var body: [String: Any] = try config.connectResolvers(network: networkDNS())
            body.merge(serverFields(server)) { $1 }
            body.merge(["name": server.name, "socksPort": config.socksPort, "httpPort": config.httpPort, "auth": false,
                        "geoBypass": config.bypassIran, "scanOver": config.tcpMode ? "udptcp" : "udp"]) { $1 }
            if manual { try await core.post("/v1/failover", ["action": "reset", "serverId": server.id]) }
            if let busyPort = LocalPort.problem(socks: config.socksPort, http: config.httpPort) { throw Problem(busyPort) }
            try Task.checkCancellation()
            // Not cancellable: an abandoned request could still open a tunnel
            // after the next transition's disconnect.
            let request = body
            try await Task { try await core.post("/v1/connect", request) }.value
            try await core.post("/v1/failover", ["action": "connected", "serverId": server.id])
            activeID = server.id
            if applied?.socksPort != config.socksPort || applied?.httpPort != config.httpPort { proxyOn = false }
            applied = config
            log("connecting to \(server.name)")
            startPolling()
        } catch {
            guard !Task.isCancelled else { return }
            log("connect failed: \(error.localizedDescription)")
            problem = error.localizedDescription
            wanted = false
            await close()
        }
    }

    private func close() async {
        stopPolling()
        phase = .off
        await restoreProxy() // first, so apps are not left on a closed proxy
        try? await core.post("/v1/disconnect")
        resetReadings()
        (activeID, applied) = (nil, nil)
    }

    /// Before quitting: put the proxy back, then stop the helper.
    func shutdown() async {
        wanted = false
        transition?.cancel()
        scanPoll?.cancel()
        stopPolling()
        await restoreProxy()
        core.stop()
    }

    private func coreCrashed() {
        scan.running = false
        guard wanted else { return }
        crashes += 1
        let delay = min(60, 1 << crashes)
        log("restarting the core in \(delay) s")
        phase = .connecting
        enqueue { model in
            try? await Task.sleep(for: .seconds(delay))
            if !Task.isCancelled { await model.open(manual: false, target: model.activeID) }
        }
    }

    private func serverFields(_ s: Server) -> [String: Any] {
        ["zone": s.zone, "pubkey": s.pubkey, "country": s.country,
         "tcpMode": config.tcpMode ? "on" : "auto", "ipv6": config.ipv6]
    }

    // MARK: Live readings

    private func resetReadings() { (status, samples, lastCounters) = (CoreStatus(), [], nil) }

    private func stopPolling() {
        poll?.cancel()
        poll = nil
    }

    /// Polls only while a connection is up: every second when a window is
    /// showing, every five when not, so the idle app does no work at all.
    private func startPolling() {
        poll?.cancel()
        poll = Task {
            while !Task.isCancelled {
                await tick()
                let interval: Duration = windowVisible || phase == .connecting ? .seconds(1) : .seconds(5)
                try? await Task.sleep(for: interval, tolerance: interval / 5)
            }
        }
    }

    private func tick() async {
        guard let fresh: CoreStatus = try? await core.get("/v1/status"), !Task.isCancelled, fresh.connected else { return }
        let now = ContinuousClock.now
        if let last = lastCounters, fresh.wireDown >= last.down, fresh.wireUp >= last.up {
            let seconds = (now - last.at) / .seconds(1)
            samples.append(Sample(id: .now, down: Double(fresh.wireDown - last.down) / seconds,
                                  up: Double(fresh.wireUp - last.up) / seconds))
            samples.removeAll { $0.id < .now - 60 }
        }
        lastCounters = (now, fresh.wireDown, fresh.wireUp)
        if status != fresh { status = fresh }
        let next = Phase.next(from: phase, authenticated: fresh.serverEverAuth, silentMs: fresh.serverSilentMs)
        if next != phase {
            phase = next
            log("state: \(next)")
        }
        if phase == .connected {
            crashes = 0
            if config.systemProxy && !proxyOn { await applyProxy() }
            rememberResolvers()
        }
        if now - lastFailoverCheck >= .seconds(5) {
            lastFailoverCheck = now
            await checkFailover()
        }
    }

    /// Without a scan, the resolvers this session verified make the next
    /// connect fast. A scan's own results are never replaced, only topped up.
    private func rememberResolvers() {
        let key = config.resolverSource.rawValue, pool = config.pools[key] ?? []
        guard applied?.resolverSource == config.resolverSource, pool.count < Config.poolSize else { return }
        let extra = status.verifiedResolvers.map(\.addr).filter {
            !pool.contains($0) && (config.resolverSource == .network || !status.networkResolvers.contains($0))
        }
        guard !extra.isEmpty else { return }
        config.pools[key] = Array((pool + extra).prefix(Config.poolSize))
    }

    /// The core owns the policy (core/failover.go, shared by every client):
    /// it says when to reconnect and which server to try next.
    private func checkFailover() async {
        let candidates: [[String: Any]] = config.servers.map { server in
            var c: [String: Any] = ["id": server.id]
            if let ms = server.latencyMs, let at = server.testedAt {
                c["healthy"] = ms >= 0
                c["latencyMs"] = ms
                c["testedAtMs"] = Int64(at.timeIntervalSince1970 * 1000)
            }
            return c
        }
        guard let v: FailoverVerdict = try? await core.post("/v1/failover", [
            "action": "evaluate", "networkUp": networkUp, "candidates": candidates,
        ]), !Task.isCancelled, wanted, v.verdict != "ok" else { return }
        let target = v.verdict == "switch" && config.autoSwitch && v.nextId > 0 ? v.nextId : activeID
        log(target == activeID ? "server silent; reconnecting" : "server silent; switching server")
        enqueue { await $0.open(manual: false, target: target) }
    }

    // MARK: System proxy

    private func applyProxy() async {
        do {
            try await proxy.enable(socksPort: applied?.socksPort ?? config.socksPort, httpPort: applied?.httpPort ?? config.httpPort)
            proxyOn = true
        } catch {
            problem = error.localizedDescription
            config.systemProxy = false
            await restoreProxy()
        }
    }

    private func restoreProxy() async {
        do {
            try await proxy.restore()
            proxyOn = false
        } catch { problem = error.localizedDescription }
    }

    func setSystemProxy(_ on: Bool) {
        config.systemProxy = on
        Task {
            if !on { await restoreProxy() } else if phase == .connected { await applyProxy() }
        }
    }

    // MARK: Live settings

    /// Saves new proxy ports and moves a running connection onto them.
    /// Returns what is wrong with them, if anything.
    func setPorts(socks: Int?, http: Int?) -> String? {
        let own = Set([applied?.socksPort, applied?.httpPort].compactMap { $0 })
        if let problem = LocalPort.problem(socks: socks, http: http, own: own) { return problem }
        (config.socksPort, config.httpPort) = (socks!, http!)
        if isOn && needsReconnect { connect(activeID) }
        return nil
    }

    func setBypassIran(_ on: Bool) {
        config.bypassIran = on
        if isOn { Task { try? await core.post("/v1/live-settings", ["geoBypass": on]) } }
    }

    // MARK: Servers

    func test(_ servers: [Server]) async {
        do { try await core.ensureRunning() } catch { return problem = error.localizedDescription }
        // Each test opens its own tunnel, so only three run at once.
        await withTaskGroup(of: Void.self) { group in
            for (i, server) in servers.enumerated() {
                if i >= 3 { await group.next() }
                group.addTask { await self.testOne(server) }
            }
        }
    }

    private func testOne(_ server: Server) async {
        guard !Task.isCancelled, testing.insert(server.id).inserted else { return }
        defer { testing.remove(server.id) }
        do {
            let body = serverFields(server).merging(try config.scanResolvers(network: networkDNS())) { $1 }
            let result: ServerTest = try await core.post("/v1/test-server", body)
            guard let i = config.servers.firstIndex(where: { $0.id == server.id }) else { return }
            config.servers[i].latencyMs = result.ok ? result.latencyMs : -1
            config.servers[i].testedAt = .now
        } catch where !Task.isCancelled { problem = error.localizedDescription } catch {}
    }

    func delete(_ id: Int64) {
        if id == activeID { disconnect() }
        config.remove(id)
    }

    /// Returns how many servers the subscription holds.
    func refreshSubscription(_ text: String) async throws -> Int {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespaces)), url.scheme == "https", url.host() != nil else {
            throw Problem("A subscription link must start with https://")
        }
        let c = URLSessionConfiguration.ephemeral
        // Through the tunnel when it is up: the host may be blocked without it.
        c.connectionProxyDictionary = phase == .connected
            ? ["HTTPSEnable": 1, "HTTPSProxy": "127.0.0.1", "HTTPSPort": applied?.httpPort ?? config.httpPort] : [:]
        c.timeoutIntervalForResource = 60
        let (data, response) = try await URLSession(configuration: c).data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 2 << 20 else {
            throw Problem("The subscription server did not return a server list.")
        }
        let servers = ServerLink.parseSubscription(data)
        guard !servers.isEmpty else { throw Problem("That link has no Unbar servers in it.") }
        config.replaceSubscription(with: servers)
        config.subscriptionURL = url.absoluteString
        if let activeID, !config.servers.contains(where: { $0.id == activeID }) { disconnect() }
        return servers.count
    }

    // MARK: Resolver scan

    func startScan() {
        guard let server = active ?? selected else { return }
        let source = config.resolverSource.rawValue
        scanPoll?.cancel()
        scan = ScanStatus(running: true)
        scanPoll = Task {
            do {
                try await core.ensureRunning()
                let body = serverFields(server).merging(try config.scanResolvers(network: networkDNS())) { $1 }
                    .merging(["scanOver": config.tcpMode ? "udptcp" : "udp"]) { $1 }
                try await core.post("/v1/scan/start", body)
                repeat {
                    try await Task.sleep(for: .seconds(1), tolerance: .milliseconds(200))
                    scan = try await core.get("/v1/scan")
                } while scan.running
                // Stopping early still keeps what was verified up to then.
                if !scan.verified.isEmpty {
                    config.pools[source] = Array(scan.verified.map(\.addr).prefix(Config.poolSize))
                }
            } catch {
                scan.running = false
                if !Task.isCancelled { problem = error.localizedDescription }
            }
        }
    }

    func stopScan() { Task { try? await core.post("/v1/scan/stop") } }

    func setCustomResolvers(_ list: [String]) {
        guard list != config.customResolvers else { return }
        config.customResolvers = list
        config.pools["custom"] = nil // results of the old list do not apply
    }

    // MARK: System events

    private func observeSystem() {
        monitor.pathUpdateHandler = { path in Task { @MainActor in self.pathChanged(path) } }
        monitor.start(queue: .main)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { self.recheckSoon() }
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                let visible = NSApp.windows.contains { $0.canBecomeMain && $0.occlusionState.contains(.visible) }
                guard visible != self.windowVisible else { return }
                self.windowVisible = visible
                if visible && self.poll != nil { self.startPolling() }
            }
        }
    }

    private func pathChanged(_ path: NWPath) {
        defer { lastPath = path }
        networkUp = path.status == .satisfied
        guard let lastPath, path != lastPath, isOn else { return }
        Task { try? await core.post("/v1/failover", ["action": "networkChanged"]) }
        if networkUp { recheckSoon() }
    }

    /// After a wake or network change the tunnel usually recovers by itself.
    /// If the server is still silent after ten seconds, reconnect rather than
    /// wait for the 45-second failover rule.
    private func recheckSoon() {
        guard wanted else { return }
        recheck?.cancel()
        recheck = Task {
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled, wanted, networkUp else { return }
            if proxyOn { await applyProxy() } // the new network is another service
            let dnsMoved = applied?.resolverSource == .network
                && !networkDNS().contains { dns in status.resolverMetrics.contains { $0.addr == dns } }
            if status.serverSilentMs > 8_000 || dnsMoved {
                log("network changed; reconnecting")
                enqueue { await $0.open(manual: false, target: $0.activeID) }
            }
        }
    }
}
