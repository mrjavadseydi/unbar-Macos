// Points macOS at Unbar's local proxies, and puts back exactly what was there.
//
// Reads use SystemConfiguration; writes use `networksetup`, the only way to
// change proxies without installing a privileged helper.
import Foundation
import SystemConfiguration

actor SystemProxy {
    /// `ours` is the port Unbar set, to recognise its own setting later.
    private struct Saved: Codable { var enabled: Bool; var host: String; var port: Int; var ours = 0 }

    /// networksetup's verb and the SystemConfiguration keys for the same setting.
    private static let kinds = [
        (verb: "socksfirewallproxy", enable: "SOCKSEnable", host: "SOCKSProxy", port: "SOCKSPort"),
        (verb: "webproxy", enable: "HTTPEnable", host: "HTTPProxy", port: "HTTPPort"),
        (verb: "securewebproxy", enable: "HTTPSEnable", host: "HTTPSProxy", port: "HTTPSPort"),
    ]

    /// service -> verb -> the user's own setting. On disk, so a crash cannot lose it.
    private var saved: [String: [String: Saved]]
    private let file: URL

    init(directory: URL) {
        file = directory.appending(path: "proxy-restore.json")
        saved = (try? JSONDecoder().decode([String: [String: Saved]].self, from: Data(contentsOf: file))) ?? [:]
    }

    /// Applies to every network service that is up now. Call again after a
    /// network change; services already pointing at Unbar are left alone.
    // ponytail: explicit proxies only; a service with an automatic (PAC) proxy keeps it.
    func enable(socksPort: Int, httpPort: Int) throws {
        let services = Self.activeServices()
        guard !services.isEmpty else { throw Problem("No active network connection to set the proxy on.") }
        for (name, current) in services {
            for kind in Self.kinds {
                let port = kind.verb == "socksfirewallproxy" ? socksPort : httpPort
                let now = Self.read(current, kind)
                if now.enabled, now.host == "127.0.0.1", now.port == port { continue }
                var old = saved[name]?[kind.verb] ?? now
                old.ours = port
                saved[name, default: [:]][kind.verb] = old
                try persist() // before the change, never after
                try Self.networksetup("-set\(kind.verb)", name, "127.0.0.1", "\(port)")
                try Self.networksetup("-set\(kind.verb)state", name, "on")
            }
        }
    }

    /// Puts the user's settings back. Safe to call when nothing was changed.
    func restore() throws {
        var failure: Error?
        let services = Self.services()
        for (name, kinds) in saved {
            let service = services.first { SCNetworkServiceGetName($0) as String? == name }
            let current = service.map(Self.proxies) ?? [:]
            for (verb, old) in kinds {
                // Switched on for something else since: another app owns it now.
                let now = Self.read(current, Self.kinds.first { $0.verb == verb }!)
                if service == nil || now.enabled && (now.host, now.port) != ("127.0.0.1", old.ours) {
                    saved[name]?[verb] = nil
                    continue
                }
                do {
                    if !old.host.isEmpty { try Self.networksetup("-set\(verb)", name, old.host, "\(old.port)") }
                    // Last, because setting a host also switches the proxy on.
                    try Self.networksetup("-set\(verb)state", name, old.enabled ? "on" : "off")
                    saved[name]?[verb] = nil
                } catch { failure = error }
            }
            if saved[name]?.isEmpty == true { saved[name] = nil }
        }
        try persist()
        if let failure { throw failure }
    }

    private func persist() throws {
        if saved.isEmpty { try? FileManager.default.removeItem(at: file) } else {
            try JSONEncoder().encode(saved).write(to: file, options: .atomic)
        }
    }

    private static func read(_ current: [String: Any], _ kind: (verb: String, enable: String, host: String, port: String)) -> Saved {
        Saved(enabled: current[kind.enable] as? Int == 1, host: current[kind.host] as? String ?? "",
              port: current[kind.port] as? Int ?? 0)
    }

    private static func services() -> [SCNetworkService] {
        guard let prefs = SCPreferencesCreate(nil, "Unbar" as CFString, nil), let set = SCNetworkSetCopyCurrent(prefs)
        else { return [] }
        return SCNetworkSetCopyServices(set) as? [SCNetworkService] ?? []
    }

    private static func proxies(_ service: SCNetworkService) -> [String: Any] {
        SCNetworkServiceCopyProtocol(service, kSCNetworkProtocolTypeProxies)
            .flatMap { SCNetworkProtocolGetConfiguration($0) as? [String: Any] } ?? [:]
    }

    /// Enabled services that hold an IPv4 or IPv6 address, with their proxy settings.
    private static func activeServices() -> [String: [String: Any]] {
        let keys = SCDynamicStoreCopyKeyList(nil, "State:/Network/Service/[^/]+/IPv[46]" as CFString) as? [String] ?? []
        let up = Set(keys.map { $0.split(separator: "/")[3] }.map(String.init))
        var found: [String: [String: Any]] = [:]
        for service in services() where SCNetworkServiceGetEnabled(service) {
            guard let id = SCNetworkServiceGetServiceID(service) as String?, up.contains(id),
                  let name = SCNetworkServiceGetName(service) as String? else { continue }
            found[name] = proxies(service)
        }
        return found
    }

    private static func networksetup(_ arguments: String...) throws {
        let p = Process(), output = Pipe()
        p.executableURL = URL(filePath: "/usr/sbin/networksetup")
        p.arguments = arguments
        (p.standardOutput, p.standardError) = (output, output)
        try p.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        // networksetup reports some failures as text with exit code 0.
        guard p.terminationStatus == 0, !text.contains("Error"), !text.contains("requires admin") else {
            throw Problem("macOS refused to change the system proxy: \(text.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
    }
}

/// The DNS servers macOS got from the current network.
func networkDNS() -> [String] {
    let dns = SCDynamicStoreCopyValue(nil, "State:/Network/Global/DNS" as CFString) as? [String: Any]
    return (dns?["ServerAddresses"] as? [String] ?? [])
        .filter { !$0.lowercased().hasPrefix("fe80") && !$0.contains("%") }.compactMap(ResolverList.normalize)
}
