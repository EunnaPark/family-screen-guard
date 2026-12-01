import Network
import NetworkExtension
import os.log

private let kAppGroup  = "group.com.guardapp.familyScreenGuard"
private let kBlocklist = "dns_blocklist"
private let kDarwinNotif: CFString = "com.guardapp.blocklistChanged" as CFString

private let logger = Logger(
    subsystem: "com.guardapp.familyScreenGuard.dns-proxy",
    category: "dns"
)

// MARK: - DNSProxyProvider

class DNSProxyProvider: NEDNSProxyProvider {

    private var blocklist: Set<String> = []
    // observerToken keeps the Darwin notification alive
    private var observerToken: AnyObject?

    // MARK: Lifecycle

    override func startProxy(options: [String: Any]? = nil) async throws {
        loadBlocklist()
        registerBlocklistObserver()
        logger.info("DNS proxy started — \(self.blocklist.count) domains blocked")
    }

    override func stopProxy(with reason: NEProviderStopReason) async {
        unregisterBlocklistObserver()
        logger.info("DNS proxy stopped (reason \(reason.rawValue))")
    }

    // MARK: Flow handling

    override func handleNewFlow(_ flow: NEAppProxyFlow) -> Bool {
        guard let udpFlow = flow as? NEAppProxyUDPFlow else { return false }

        udpFlow.open(withLocalEndpoint: nil) { [weak self] error in
            guard let self else { return }
            if let error {
                logger.error("Flow open error: \(error.localizedDescription)")
                return
            }
            Task { await self.handleDNSFlow(udpFlow) }
        }
        return true
    }

    // MARK: - DNS loop

    private func handleDNSFlow(_ flow: NEAppProxyUDPFlow) async {
        while true {
            let (datagrams, endpoints) = await readDatagrams(from: flow)
            guard !datagrams.isEmpty else { break }

            var responses: [Data]       = []
            var responseEndpoints: [NWEndpoint] = []

            for (query, endpoint) in zip(datagrams, endpoints) {
                let domain = parseDomain(from: query)
                logger.debug("Query: \(domain ?? "?")")

                let response: Data
                if let domain, isBlocked(domain) {
                    logger.info("Blocked: \(domain)")
                    response = buildNXDOMAIN(for: query)
                } else if let forwarded = try? await forwardQuery(query) {
                    response = forwarded
                } else {
                    response = buildNXDOMAIN(for: query)
                }
                responses.append(response)
                responseEndpoints.append(endpoint)
            }

            await writeDatagrams(responses, sentBy: responseEndpoints, to: flow)
        }
    }

    // MARK: - Async wrappers

    private func readDatagrams(from flow: NEAppProxyUDPFlow) async -> ([Data], [NWEndpoint]) {
        await withCheckedContinuation { cont in
            flow.readDatagrams { data, endpoints, error in
                if let error { logger.debug("Read error: \(error.localizedDescription)") }
                cont.resume(returning: (data ?? [], endpoints ?? []))
            }
        }
    }

    private func writeDatagrams(
        _ datagrams: [Data],
        sentBy endpoints: [NWEndpoint],
        to flow: NEAppProxyUDPFlow
    ) async {
        await withCheckedContinuation { cont in
            flow.writeDatagrams(datagrams, sentBy: endpoints) { _ in cont.resume() }
        }
    }

    // MARK: - Blocklist

    private func loadBlocklist() {
        let domains = UserDefaults(suiteName: kAppGroup)?
            .stringArray(forKey: kBlocklist) ?? []
        blocklist = Set(domains.map { $0.lowercased() })
    }

    private func isBlocked(_ domain: String) -> Bool {
        let lower = domain.lowercased()
        if blocklist.contains(lower) { return true }
        // 상위 도메인 확인 (예: "ads.tiktok.com" → "tiktok.com")
        var parts = lower.split(separator: ".")
        while parts.count > 2 {
            parts.removeFirst()
            if blocklist.contains(parts.joined(separator: ".")) { return true }
        }
        return false
    }

    // MARK: - Darwin notification for real-time blocklist updates

    private func registerBlocklistObserver() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterAddObserver(
            center,
            Unmanaged.passRetained(self).toOpaque(),
            { _, observer, _, _, _ in
                guard let ptr = observer else { return }
                let me = Unmanaged<DNSProxyProvider>.fromOpaque(ptr).takeUnretainedValue()
                me.loadBlocklist()
                logger.info("Blocklist reloaded — \(me.blocklist.count) domains")
            },
            kDarwinNotif, nil, .deliverImmediately
        )
    }

    private func unregisterBlocklistObserver() {
        CFNotificationCenterRemoveObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passRetained(self).toOpaque(),
            CFNotificationName(kDarwinNotif), nil
        )
    }

    // MARK: - DNS parsing

    /// RFC 1035 §4.1.2 — domain name from QNAME field (offset 12)
    private func parseDomain(from data: Data) -> String? {
        guard data.count > 12 else { return nil }
        var i = 12
        var labels: [String] = []
        while i < data.count {
            let len = Int(data[i])
            guard len > 0 else { break }
            if len & 0xC0 == 0xC0 { break }   // pointer — skip
            i += 1
            guard i + len <= data.count else { return nil }
            if let label = String(bytes: data[i ..< i + len], encoding: .utf8) {
                labels.append(label)
            }
            i += len
        }
        return labels.isEmpty ? nil : labels.joined(separator: ".")
    }

    /// Build a minimal NXDOMAIN response that mirrors the query header + question section.
    private func buildNXDOMAIN(for query: Data) -> Data {
        var r = query
        guard r.count >= 12 else { return r }
        // Flags: QR=1 OPCODE=0 AA=0 TC=0 RD=copy RA=1 Z=0 RCODE=3
        r[2] = 0x80 | (query[2] & 0x01)   // keep RD bit
        r[3] = 0x83                         // RA=1, RCODE=3 (NXDOMAIN)
        r[6] = 0; r[7] = 0                  // ANCOUNT = 0
        r[8] = 0; r[9] = 0                  // NSCOUNT = 0
        r[10] = 0; r[11] = 0                // ARCOUNT = 0
        return r
    }

    // MARK: - DNS forwarding (8.8.8.8 UDP, bypasses this proxy)

    private func forwardQuery(_ query: Data) async throws -> Data {
        try await withCheckedThrowingContinuation { cont in
            let conn = NWConnection(
                host: "8.8.8.8",
                port: 53,
                using: .udp
            )
            var finished = false

            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    conn.send(content: query, completion: .contentProcessed { _ in })
                    conn.receiveMessage { content, _, _, error in
                        guard !finished else { return }
                        finished = true
                        if let data = content {
                            cont.resume(returning: data)
                        } else {
                            cont.resume(throwing: error ?? NSError(
                                domain: "DNSProxy", code: -1,
                                userInfo: [NSLocalizedDescriptionKey: "empty DNS response"]
                            ))
                        }
                        conn.cancel()
                    }
                case .failed(let err):
                    guard !finished else { return }
                    finished = true
                    cont.resume(throwing: err)
                default: break
                }
            }
            conn.start(queue: .global(qos: .userInitiated))
        }
    }
}
