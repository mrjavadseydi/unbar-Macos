// Pure rules with no UI, network or process code, so Tests/ can cover them.
// Formats and thresholds follow the other Unbar clients.
import Foundation

nonisolated struct Server: Codable, Identifiable, Hashable, Sendable {
    var id: Int64 = 0
    var name: String
    var zone: String
    var pubkey: String
    var country = "IR"
    var fromSubscription = false
    /// Last test result: nil = never tested, -1 = unreachable.
    var latencyMs: Int64?
    var testedAt: Date?

    /// Same link format the Android, iOS, Windows and Linux clients read.
    var shareLink: String {
        let payload = ["name": name, "zone": zone, "pubkey": pubkey, "country": country]
        let json = (try? JSONSerialization.data(withJSONObject: payload, options: .sortedKeys)) ?? Data()
        return "unbar://" + json.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

nonisolated enum ResolverSource: String, Codable, CaseIterable, Sendable { case builtin, custom, network }

nonisolated struct Config: Codable, Equatable, Sendable {
    var servers: [Server] = []
    var nextID: Int64 = 1
    var selectedID: Int64 = 0
    var subscriptionURL = ""
    var socksPort = 1080
    var httpPort = 8080
    var systemProxy = true
    var connectOnLaunch = false
    var fastest = false
    var autoSwitch = true
    var tcpMode = false
    var ipv6 = true
    var bypassIran = false
    var resolverSource = ResolverSource.builtin
    var customResolvers: [String] = []
    /// Best resolvers a scan verified, per source, best first.
    var pools: [String: [String]] = [:]

    /// Missing keys take their defaults, so older files keep loading.
    static func load(_ data: Data) throws -> Config {
        guard let saved = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              var merged = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Config())) as? [String: Any]
        else { throw Problem("The settings file is not valid.") }
        merged.merge(saved) { $1 }
        return try JSONDecoder().decode(Config.self, from: JSONSerialization.data(withJSONObject: merged))
    }

    mutating func add(_ server: Server) -> Int64 {
        var server = server
        if let i = servers.firstIndex(where: { $0.zone == server.zone && $0.pubkey == server.pubkey }) {
            server.id = servers[i].id
            servers[i] = server
        } else {
            server.id = nextID
            nextID += 1
            servers.append(server)
        }
        if !servers.contains(where: { $0.id == selectedID }) { selectedID = server.id }
        return server.id
    }

    mutating func remove(_ id: Int64) {
        servers.removeAll { $0.id == id }
        if selectedID == id { selectedID = servers.first?.id ?? 0 }
    }

    /// A refresh replaces the previous subscription's servers. Ones that are
    /// still listed keep their id (and so the selection) and test result.
    mutating func replaceSubscription(with fresh: [Server]) {
        let key = { (s: Server) in s.zone + "\0" + s.pubkey }
        let keep = Set(fresh.map(key))
        servers.removeAll { $0.fromSubscription && !keep.contains(key($0)) }
        for var server in fresh {
            if let old = servers.first(where: { key($0) == key(server) }) {
                server.fromSubscription = old.fromSubscription
                (server.latencyMs, server.testedAt) = (old.latencyMs, old.testedAt)
            } else {
                server.fromSubscription = true
            }
            _ = add(server)
        }
        if !servers.contains(where: { $0.id == selectedID }) { selectedID = servers.first?.id ?? 0 }
    }

    // MARK: Resolvers

    static let poolSize = 24

    func pool(network: [String]) -> [String] {
        let saved = pools[resolverSource.rawValue] ?? []
        // Another network's DNS servers are useless here.
        return resolverSource == .network ? saved.filter(network.contains) : saved
    }

    func resolverList(network: [String]) -> [String] {
        switch resolverSource {
        case .builtin: []
        case .custom: customResolvers
        case .network: network
        }
    }

    /// Resolver fields for /v1/connect: the saved pool starts the session and
    /// the rest of the list follows as candidates.
    func connectResolvers(network: [String]) throws -> [String: String] {
        let pool = pool(network: network)
        let seed = pool.joined(separator: ",")
        if resolverSource == .builtin {
            return ["resolverMode": "DISCOVERY", "resolvers": seed, "probeResolvers": seed]
        }
        let list = try nonEmptyList(network: network)
        let first = pool.isEmpty ? list.joined(separator: ",") : seed
        return ["resolverMode": "CUSTOM", "resolvers": first, "probeResolvers": first,
                "userCandidates": pool.isEmpty ? "" : list.filter { !pool.contains($0) }.joined(separator: ",")]
    }

    /// Resolver fields for scans and server tests: always the whole list.
    func scanResolvers(network: [String]) throws -> [String: String] {
        if resolverSource == .builtin { return ["resolverMode": "DISCOVERY", "resolvers": ""] }
        return ["resolverMode": "CUSTOM", "resolvers": try nonEmptyList(network: network).joined(separator: ",")]
    }

    private func nonEmptyList(network: [String]) throws -> [String] {
        let list = resolverList(network: network)
        guard list.isEmpty else { return list }
        throw Problem(resolverSource == .network
            ? "This network gives no DNS servers. Choose another resolver source."
            : "Your resolver list is empty. Add resolvers or choose another source.")
    }
}

/// An error whose text is written for the person using the app.
nonisolated struct Problem: LocalizedError, Equatable {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

// MARK: - Server links and subscriptions

nonisolated enum ServerLink {
    /// Accepts unbar:// links (base64 JSON, import?data=, or zone?pubkey=),
    /// plain JSON, and bare base64 JSON.
    static func parse(_ text: String) throws -> Server {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("{") { return try fromJSON(Data(text.utf8)) }
        guard text.lowercased().hasPrefix("unbar://") else {
            guard let data = base64(text) else { throw Problem("That is not an Unbar server link.") }
            return try fromJSON(data)
        }
        let rest = String(text.dropFirst("unbar://".count))
        let query = URLComponents(string: text)?.queryItems ?? []
        func item(_ name: String) -> String? { query.first { $0.name == name }?.value }

        let payload = rest.lowercased().hasPrefix("import?") ? item("data") ?? ""
            : String(rest.prefix { $0 != "?" })
        if let data = base64(payload), data.first == UInt8(ascii: "{") { return try fromJSON(data) }
        // '+' in a hand-written query means '+', but some tools decode it to a space.
        let key = (item("pubkey") ?? item("key") ?? "").replacingOccurrences(of: " ", with: "+")
        return try make(name: item("name"), zone: item("zone") ?? payload, pubkey: key, country: item("country"))
    }

    static func make(name: String?, zone: String, pubkey: String, country: String?) throws -> Server {
        var zone = zone.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if zone.hasSuffix("/") { zone.removeLast() }
        if zone.hasSuffix(".") { zone.removeLast() }
        let labels = zone.split(separator: ".", omittingEmptySubsequences: false)
        let validZone = zone.count <= 253 && labels.count > 1 && labels.allSatisfy { label in
            (1...63).contains(label.count) && !label.hasPrefix("-") && !label.hasSuffix("-")
                && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        } && !labels.allSatisfy { $0.allSatisfy(\.isNumber) }
        guard validZone else { throw Problem("The zone must be a domain name, such as t.example.com.") }
        guard let key = base64(pubkey), key.count == 32 else {
            throw Problem("The public key must be 32 bytes in base64.")
        }
        let trimmed = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let country = (country ?? "").trimmingCharacters(in: .whitespaces).uppercased()
        return Server(name: trimmed.isEmpty ? zone : String(trimmed.prefix(100)), zone: zone,
                      pubkey: key.base64EncodedString(), country: country.isEmpty ? "IR" : country)
    }

    private static func fromJSON(_ data: Data) throws -> Server {
        struct Exported: Decodable { var name, zone, pubkey, country: String? }
        guard let e = try? JSONDecoder().decode(Exported.self, from: data) else {
            throw Problem("That is not an Unbar server config.")
        }
        return try make(name: e.name, zone: e.zone ?? "", pubkey: e.pubkey ?? "", country: e.country)
    }

    /// A subscription is a JSON array of configs or links, one config, an
    /// object wrapping either, or one link per line. Bad entries are skipped
    /// so one of them cannot reject the whole list.
    static func parseSubscription(_ data: Data) -> [Server] {
        var seen = Set<String>()
        return entries(data).compactMap { try? parse($0) }.filter { seen.insert($0.zone + "\0" + $0.pubkey).inserted }
    }

    private static func entries(_ data: Data) -> [String] {
        if let json = try? JSONSerialization.jsonObject(with: data) { return entries(json: json) }
        return String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\u{FEFF}")).split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    private static func entries(json: Any) -> [String] {
        if let text = json as? String { return [text] }
        if let array = json as? [Any] { return array.flatMap { entries(json: $0) } }
        guard let object = json as? [String: Any] else { return [] }
        for key in ["servers", "configs", "data"] { if let inner = object[key] { return entries(json: inner) } }
        return (try? JSONSerialization.data(withJSONObject: object)).map { [String(decoding: $0, as: UTF8.self)] } ?? []
    }

    /// Standard or URL-safe alphabet, with or without padding.
    static func base64(_ text: String) -> Data? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            .replacingOccurrences(of: "=", with: "")
        guard !text.isEmpty else { return nil }
        text += String(repeating: "=", count: (4 - text.count % 4) % 4)
        return Data(base64Encoded: text)
    }
}

// MARK: - Resolver lists

nonisolated enum ResolverList {
    /// Splits on commas, semicolons and whitespace. Each entry is an IP with
    /// an optional port (53 by default) or a CIDR range.
    static func parse(_ text: String) -> (valid: [String], invalid: [String]) {
        var seen = Set<String>(), valid: [String] = [], invalid: [String] = []
        for token in text.split(whereSeparator: { ",;".contains($0) || $0.isWhitespace }).map(String.init)
        where seen.insert(token).inserted {
            guard let entry = normalize(token) else { invalid.append(token); continue }
            if entry == token || seen.insert(entry).inserted { valid.append(entry) }
        }
        return (valid, invalid)
    }

    static func normalize(_ token: String) -> String? {
        if let slash = token.firstIndex(of: "/") {
            let host = token[..<slash].trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            guard let bytes = address(host), let prefix = Int(token[token.index(after: slash)...]),
                  (0...bytes.count * 8).contains(prefix) else { return nil }
            let masked = bytes.enumerated().map { i, byte in
                byte & UInt8(truncatingIfNeeded: 0xFF00 >> min(8, max(0, prefix - i * 8)))
            }
            return text(masked) + "/\(prefix)"
        }
        var host = token, port = 53
        func setPort(_ s: Substring) -> Bool {
            guard let p = Int(s), (1...65535).contains(p) else { return false }
            port = p
            return true
        }
        if token.hasPrefix("[") {
            guard let close = token.firstIndex(of: "]") else { return nil }
            host = String(token[token.index(after: token.startIndex)..<close])
            let rest = token[token.index(after: close)...]
            guard rest.isEmpty || (rest.hasPrefix(":") && setPort(rest.dropFirst())) else { return nil }
        } else if token.filter({ $0 == ":" }).count == 1, let colon = token.firstIndex(of: ":") {
            host = String(token[..<colon])
            guard setPort(token[token.index(after: colon)...]) else { return nil }
        }
        guard let bytes = address(host) else { return nil }
        return bytes.count == 4 ? "\(text(bytes)):\(port)" : "[\(text(bytes))]:\(port)"
    }

    private static func address(_ host: String) -> [UInt8]? {
        for (family, size) in [(AF_INET, 4), (AF_INET6, 16)] {
            var bytes = [UInt8](repeating: 0, count: size)
            if inet_pton(family, host, &bytes) == 1 { return bytes }
        }
        return nil
    }

    private static func text(_ bytes: [UInt8]) -> String {
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        inet_ntop(bytes.count == 4 ? AF_INET : AF_INET6, bytes, &buffer, socklen_t(buffer.count))
        return String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }
}

// MARK: - Local ports

nonisolated enum LocalPort {
    /// Why these ports cannot be used, or nil if they can. `own` lists ports
    /// Unbar itself is listening on, which are about to be released.
    static func problem(socks: Int?, http: Int?, own: Set<Int> = []) -> String? {
        guard let socks, let http, [socks, http].allSatisfy((1024...65535).contains) else {
            return "Ports must be numbers from 1024 to 65535." // below 1024 needs root
        }
        guard socks != http else { return "SOCKS5 and HTTP need different ports." }
        return [socks, http].first { !own.contains($0) && !isFree($0) }
            .map { "Another app is using port \(String($0)). Choose a different one." }
    }

    /// Tries the same bind the core will do.
    static func isFree(_ port: Int) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return true } // cannot tell; the core reports a real failure
        defer { close(fd) }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(port).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
            }
        }
    }
}

// MARK: - Connection phase

nonisolated enum Phase: Equatable, Sendable {
    case off, connecting, connected, notAnswering, blocked

    /// Same thresholds as the Android, iOS and Windows clients: a server that
    /// never authenticated is blocked after 30 s; one that did is "not
    /// answering" after 15 s of silence and recovers below 10 s.
    static func next(from previous: Phase, authenticated: Bool, silentMs: Int64) -> Phase {
        guard authenticated else { return silentMs >= 30_000 ? .blocked : .connecting }
        if silentMs >= 15_000 { return .notAnswering }
        if previous == .notAnswering && silentMs >= 10_000 { return .notAnswering }
        return .connected
    }
}
