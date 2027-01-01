// The bundled Go helper (core/cmd/unbar-core) and its loopback control API.
import Foundation
import os

/// What /v1/status reports. Only the fields the app shows.
nonisolated struct CoreStatus: Decodable, Equatable {
    var connected = false
    var serverIP = ""
    var serverCountry = ""
    var uptimeMs: Int64 = 0
    var serverSilentMs: Int64 = -1
    var serverEverAuth = false
    var rttMs: Int64 = 0
    var healthyResolvers = 0
    var totalResolvers = 0
    var activeStreams = 0
    var wireUp: UInt64 = 0
    var wireDown: UInt64 = 0
    var rawUp: UInt64 = 0
    var rawDown: UInt64 = 0
    var verifiedResolvers: [VerifiedResolver] = []
    var resolverMetrics: [ResolverMetric] = []
    var networkResolvers: [String] = []
}

nonisolated struct VerifiedResolver: Decodable, Equatable { var addr: String; var rttMs: Int64 }

nonisolated struct ResolverMetric: Decodable, Equatable, Identifiable {
    var addr: String
    var transport: String?
    var healthy: Bool
    var effectiveRttMs: Double
    var loss: Double?
    var quality: Double
    var answerLimit: Int
    var dataShare: Double
    var id: String { addr }
    var lossSort: Double { loss ?? 2 } // unknown sorts last
}

nonisolated struct ScanStatus: Decodable, Equatable {
    var running = false
    var stage = 0
    var total = 0
    var tested = 0
    var done = false
    var respondingResolvers = 0
    var scanVerifiedCount = 0
    var verified: [VerifiedResolver] = []
}

nonisolated struct ServerTest: Decodable { var ok: Bool; var latencyMs: Int64 }
nonisolated struct FailoverVerdict: Decodable { var verdict: String; var nextId: Int64 }
private nonisolated struct Acknowledged: Decodable {}
private nonisolated struct Failure: Decodable { var error: String }

final class Core {
    /// Called when the helper dies without being asked to.
    var onCrash: () -> Void = {}
    var onLog: (String) -> Void = { _ in }

    private var process: Process?
    private var stdin: FileHandle?
    private var baseURL: URL?
    private var token = ""
    private var starting: Task<Void, Error>?

    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.connectionProxyDictionary = [:] // never through the system proxy, which may be us
        c.timeoutIntervalForRequest = 100 // a server test can take a while on slow resolvers
        return URLSession(configuration: c)
    }()

    func ensureRunning() async throws {
        if process?.isRunning == true, baseURL != nil { return }
        if starting == nil { starting = Task { try await launch() } }
        defer { starting = nil }
        try await starting?.value
    }

    private func launch() async throws {
        let p = Process(), input = Pipe(), output = Pipe(), errors = Pipe()
        p.executableURL = Bundle.main.bundleURL.appending(path: "Contents/Helpers/unbar-core")
        (p.standardInput, p.standardOutput, p.standardError) = (input, output, errors)
        p.terminationHandler = { dead in Task { @MainActor in self.exited(dead) } }
        baseURL = nil
        // SystemRandomNumberGenerator is cryptographically secure on Apple platforms.
        token = (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
        let ready = lines(of: output.fileHandleForReading)
        let log = lines(of: errors.fileHandleForReading)
        do { try p.run() } catch { throw Problem("The Unbar core could not start: \(error.localizedDescription)") }
        process = p
        stdin = input.fileHandleForWriting // kept open: closing it tells the helper to quit
        try stdin?.write(contentsOf: Data("{\"token\":\"\(token)\"}\n".utf8))
        Task { for await line in log { onLog(line) } }
        for await line in ready {
            guard let address = line.split(separator: "READY control=").last, line.hasPrefix("READY "),
                  let url = URL(string: "http://\(address)") else { break }
            baseURL = url
            return
        }
        throw Problem("The Unbar core stopped while starting. Open Logs for the reason.")
    }

    private func exited(_ dead: Process) {
        guard dead === process else { return }
        (process, stdin, baseURL) = (nil, nil, nil)
        onLog("core exited with code \(dead.terminationStatus)")
        onCrash()
    }

    /// Closing stdin makes the helper disconnect and exit.
    func stop() {
        let old = process
        process = nil
        baseURL = nil
        try? stdin?.close()
        stdin = nil
        old?.terminate()
    }

    func get<T: Decodable>(_ path: String) async throws -> T { try await send(path, body: nil) }

    func post<T: Decodable>(_ path: String, _ body: [String: Any] = [:]) async throws -> T {
        try await send(path, body: JSONSerialization.data(withJSONObject: body))
    }

    func post(_ path: String, _ body: [String: Any] = [:]) async throws {
        let _: Acknowledged = try await post(path, body)
    }

    private func send<T: Decodable>(_ path: String, body: Data?) async throws -> T {
        guard let baseURL else { throw Problem("The Unbar core is not running.") }
        var request = URLRequest(url: baseURL.appending(path: path))
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
        }
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw Problem((try? JSONDecoder().decode(Failure.self, from: data).error) ?? "The Unbar core gave an unexpected answer.")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}

/// Lines from a pipe, event-driven. (FileHandle.bytes does blocking reads on
/// one shared executor, so a quiet stdout would hold up stderr.)
private nonisolated func lines(of handle: FileHandle) -> AsyncStream<String> {
    AsyncStream(bufferingPolicy: .bufferingNewest(1000)) { continuation in
        let pending = OSAllocatedUnfairLock(initialState: Data())
        handle.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else {
                handle.readabilityHandler = nil
                continuation.finish()
                return
            }
            let complete = pending.withLock { buffer -> [String] in
                buffer.append(chunk)
                var found: [String] = []
                while let newline = buffer.firstIndex(of: 10) {
                    found.append(String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self))
                    buffer = Data(buffer[(newline + 1)...])
                }
                return found
            }
            complete.forEach { continuation.yield($0) }
        }
    }
}
