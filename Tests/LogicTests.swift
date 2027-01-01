import XCTest

final class LogicTests: XCTestCase {
    let key = Data(repeating: 7, count: 32).base64EncodedString()

    func testEveryLinkFormParses() throws {
        let json = #"{"name":"Berlin","zone":"T.Example.com.","pubkey":"\#(key)","country":"de"}"#
        let b64 = Data(json.utf8).base64EncodedString()
        let urlKey = key.replacingOccurrences(of: "=", with: "%3D")
        for text in [json, b64, "unbar://\(b64)", "UNBAR://\(b64)?x=1", "unbar://import?data=\(b64.replacingOccurrences(of: "=", with: ""))",
                     "unbar://t.example.com?pubkey=\(urlKey)&name=Berlin&country=DE"] {
            let s = try ServerLink.parse("  \(text)\n")
            XCTAssertEqual([s.name, s.zone, s.pubkey, s.country], ["Berlin", "t.example.com", key, "DE"], text)
        }
    }

    func testShareLinkRoundTrips() throws {
        let s = try ServerLink.make(name: "تهران / 1", zone: "a.b.co", pubkey: key, country: "IR")
        XCTAssertEqual(try ServerLink.parse(s.shareLink), s)
    }

    func testBadServersAreRefused() {
        for (zone, pubkey) in [("", key), ("localhost", key), ("1.2.3.4", key), ("-a.com", key), ("a..com", key),
                               ("a.com/x", key), ("a.com", ""), ("a.com", "AAAA")] {
            XCTAssertThrowsError(try ServerLink.make(name: nil, zone: zone, pubkey: pubkey, country: nil), "\(zone) \(pubkey)")
        }
        XCTAssertThrowsError(try ServerLink.parse("https://example.com"))
    }

    func testSubscriptionFormats() throws {
        let a = #"{"zone":"a.ex.com","pubkey":"\#(key)"}"#, b = #"{"zone":"b.ex.com","pubkey":"\#(key)"}"#
        let linkB = try ServerLink.parse(b).shareLink
        for text in ["[\(a),\(b),{\"zone\":\"bad\"},\(a)]", #"{"servers":[\#(a),"\#(linkB)"]}"#, "\u{FEFF}# mine\r\n\(a)\r\n\n\(linkB)\n"] {
            XCTAssertEqual(ServerLink.parseSubscription(Data(text.utf8)).map(\.zone), ["a.ex.com", "b.ex.com"], text)
        }
        XCTAssertTrue(ServerLink.parseSubscription(Data("<html>".utf8)).isEmpty)
    }

    func testSubscriptionRefreshKeepsManualServersAndSelection() throws {
        func s(_ z: String) throws -> Server { try ServerLink.make(name: nil, zone: z, pubkey: key, country: nil) }
        var c = Config()
        _ = c.add(try s("manual.ex.com"))
        c.replaceSubscription(with: [try s("a.ex.com"), try s("b.ex.com")])
        let b = try XCTUnwrap(c.servers.first { $0.zone == "b.ex.com" })
        c.selectedID = b.id
        c.replaceSubscription(with: [try s("b.ex.com"), try s("c.ex.com"), try s("manual.ex.com")])
        XCTAssertEqual(Set(c.servers.map(\.zone)), ["manual.ex.com", "b.ex.com", "c.ex.com"])
        XCTAssertEqual(c.selectedID, b.id)
        XCTAssertEqual(c.servers.first { $0.zone == "manual.ex.com" }?.fromSubscription, false)
        XCTAssertEqual(Set(c.servers.map(\.id)).count, 3)
    }

    func testResolverParsing() {
        let r = ResolverList.parse("1.1.1.1, 1.1.1.1:53; 8.8.8.8:5353\n5.200.14.7/20 2001:db8::1 [2001:db8::2]:54 2001:db8:ffff::/33 x 1.1.1.1:0 1.2.3.4/33")
        XCTAssertEqual(r.valid, ["1.1.1.1:53", "8.8.8.8:5353", "5.200.0.0/20", "[2001:db8::1]:53", "[2001:db8::2]:54", "2001:db8:8000::/33"])
        XCTAssertEqual(r.invalid, ["x", "1.1.1.1:0", "1.2.3.4/33"])
    }

    func testResolverPlans() throws {
        var c = Config()
        c.pools = ["builtin": ["9.9.9.9:53"], "network": ["10.0.0.1:53", "10.9.9.9:53"]]
        XCTAssertEqual(try c.connectResolvers(network: [])["resolvers"], "9.9.9.9:53")
        XCTAssertEqual(try c.scanResolvers(network: [])["resolvers"], "")
        c.resolverSource = .custom
        XCTAssertThrowsError(try c.connectResolvers(network: []))
        c.resolverSource = .network
        let plan = try c.connectResolvers(network: ["10.0.0.1:53", "10.0.0.2:53"])
        XCTAssertEqual(plan["resolvers"], "10.0.0.1:53")
        XCTAssertEqual(plan["userCandidates"], "10.0.0.2:53")
    }

    func testOldConfigFilesLoadWithDefaults() throws {
        let c = try Config.load(Data(#"{"socksPort":2080}"#.utf8))
        XCTAssertEqual(c.socksPort, 2080)
        XCTAssertEqual(c.httpPort, 8080)
        XCTAssertThrowsError(try Config.load(Data("[]".utf8)))
    }

    func testPortChecks() throws {
        // Hold a real listening port, as another app would.
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var a = sockaddr_in(), size = socklen_t(MemoryLayout<sockaddr_in>.size)
        (a.sin_family, a.sin_addr.s_addr) = (sa_family_t(AF_INET), inet_addr("127.0.0.1"))
        withUnsafeMutablePointer(to: &a) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                XCTAssertEqual(Darwin.bind(fd, $0, size), 0)
                XCTAssertEqual(listen(fd, 1), 0)
                XCTAssertEqual(getsockname(fd, $0, &size), 0)
            }
        }
        let taken = Int(in_port_t(bigEndian: a.sin_port)), free = try XCTUnwrap((20_000...20_100).first { $0 != taken && LocalPort.isFree($0) })
        XCTAssertNil(LocalPort.problem(socks: free, http: taken, own: [taken]))
        XCTAssertEqual(LocalPort.problem(socks: free, http: taken)?.contains(String(taken)), true)
        for (socks, http) in [(nil, free), (80, free), (70_000, free), (free, free)] {
            XCTAssertNotNil(LocalPort.problem(socks: socks, http: http))
        }
    }

    func testPhaseThresholds() {
        XCTAssertEqual(Phase.next(from: .connecting, authenticated: false, silentMs: 29_999), .connecting)
        XCTAssertEqual(Phase.next(from: .connecting, authenticated: false, silentMs: 30_000), .blocked)
        XCTAssertEqual(Phase.next(from: .connected, authenticated: true, silentMs: 12_000), .connected)
        XCTAssertEqual(Phase.next(from: .connected, authenticated: true, silentMs: 15_000), .notAnswering)
        XCTAssertEqual(Phase.next(from: .notAnswering, authenticated: true, silentMs: 12_000), .notAnswering)
        XCTAssertEqual(Phase.next(from: .notAnswering, authenticated: true, silentMs: 9_000), .connected)
    }
}
