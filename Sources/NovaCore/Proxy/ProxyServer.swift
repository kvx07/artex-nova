import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif os(Windows)
import WinSDK
#endif

// MARK: - Built-in recording proxy
//
// Stage 1 of MITM: no TLS termination yet.
//   • plain HTTP is relayed and recorded in full (request + response),
//   • HTTPS is tunnelled through CONNECT, with the ClientHello SNI extracted,
//     so asset discovery already sees hostnames without breaking certificates.
// Every exchange lands in the same store the workers use, so it is searchable
// and can be bound as evidence. TLS termination plugs into `handleConnect`.

public actor ProxyServer {
    public struct Status: Sendable {
        public var running: Bool
        public var port: UInt16
        public var connections: Int
        public var recorded: Int
        public var mitm: Int
        public var streaming: Int
        public var websocket: Int
        public var taskID: Int64?
    }

    private let store: Store
    private let taskID: Int64?
    private let intercept: Bool
    private let authority = CertificateAuthority()
    private var listener: SocketListener?
    private var isRunning = false
    private var connections = 0
    private var recorded = 0

    public init(store: Store, taskID: Int64? = nil, intercept: Bool = false) {
        self.store = store
        self.taskID = taskID
        self.intercept = intercept
    }

    @discardableResult
    public func start(port: UInt16 = 8888) throws -> UInt16 {
        guard listener == nil else { return listener?.port ?? port }
        let listener = try SocketListener(port: port)
        self.listener = listener
        self.isRunning = true
        let store = self.store
        let taskID = self.taskID
        var proxyIntentID: Int64?
        if let taskID, let task = try? store.tasks.get(taskID) {
            proxyIntentID = Self.ensureProxyIntent(store: store, explorationID: task.explorationID)
        }
        let interceptEnabled = intercept
        let authorityRef = authority
        Task.detached(priority: .userInitiated) {
            while let fd = listener.accept() {
                let server = ProxyConnectionHandler(
                    store: store, taskID: taskID, intentID: proxyIntentID,
                    intercept: interceptEnabled, authority: interceptEnabled ? authorityRef : nil
                )
                Task.detached(priority: .userInitiated) {
                    await server.handle(fd: fd)
                }
            }
        }
        return listener.port
    }

    /// One container intent per exploration holds all proxy-discovered assets.
    public static func ensureProxyIntent(store: Store, explorationID: Int64) -> Int64? {
        if let existing = (try? store.graph.nodes(explorationID: explorationID, kind: .intent, limit: 500))?
            .first(where: { $0.title == "代理流量采集" }) {
            return existing.id
        }
        return try? store.graph.addNode(
            explorationID: explorationID, kind: .intent, state: .done,
            title: "代理流量采集", body: "由内置录制代理写入的资产与域名", origin: "proxy"
        )
    }

    public func stop() {
        listener?.close()
        listener = nil
        isRunning = false
    }

    public func status() -> Status {
        let recorded = (try? store.db.scalarInt("SELECT COUNT(*) FROM exchanges WHERE source LIKE 'proxy%'")) ?? 0
        let mitm = (try? store.db.scalarInt("SELECT COUNT(*) FROM exchanges WHERE source='proxy-mitm'")) ?? 0
        let streaming = (try? store.db.scalarInt("SELECT COUNT(*) FROM exchanges WHERE source='proxy-sse'")) ?? 0
        let websocket = (try? store.db.scalarInt("SELECT COUNT(*) FROM exchanges WHERE source='proxy-ws'")) ?? 0
        return Status(
            running: isRunning, port: listener?.port ?? 0, connections: 0,
            recorded: recorded, mitm: mitm, streaming: streaming, websocket: websocket, taskID: taskID
        )
    }
}

// MARK: - Per-connection handling

struct ProxyConnectionHandler: Sendable {
    let store: Store
    let taskID: Int64?
    let intentID: Int64?
    let intercept: Bool
    let authority: CertificateAuthority?

    func handle(fd: Int) async {
        defer { SocketIO.close(fd) }
        Self.setSocketTimeout(fd)
        guard let request = HTTPParser.parse(fd) else { return }

        if request.method.uppercased() == "CONNECT" {
            await handleConnect(fd: fd, request: request)
        } else {
            await handlePlain(fd: fd, request: request)
        }
    }

    // MARK: CONNECT tunnel

    private func handleConnect(fd: Int, request: HTTPRequest) async {
        let target = request.path
        let parts = target.split(separator: ":")
        let host = String(parts.first ?? "")
        let port = UInt16(parts.count > 1 ? (Int(parts[1]) ?? 443) : 443)

        #if canImport(Security)
        if intercept, let authority, Self.isDomain(host) {
            await handleMITM(fd: fd, host: host, authority: authority)
            return
        }
        #endif

        guard !host.isEmpty, let upstream = Self.connect(host: host, port: port) else {
            _ = SocketIO.write(fd, Data("HTTP/1.1 502 Bad Gateway\r\n\r\n".utf8))
            return
        }
        defer { SocketIO.close(upstream) }

        let established = "HTTP/1.1 200 Connection Established\r\nProxy-Agent: ARTEX-Nova\r\n\r\n"
        guard SocketIO.write(fd, Data(established.utf8)) else { return }

        let started = Date()
        let sniBox = SNIBox()

        await pump(client: fd, upstream: upstream, sniffer: sniBox)

        let elapsed = Int(Date().timeIntervalSince(started) * 1000)
        let serverName = sniBox.value ?? host
        var headers: [String: String] = ["X-Nova-Proxy": "CONNECT", "X-Nova-Target": "\(host):\(port)"]
        if let sni = sniBox.value { headers["X-Nova-SNI"] = sni }

        let exchange = Exchange(
            taskID: taskID, sessionID: "proxy", method: "CONNECT",
            url: "https://\(host):\(port)", host: serverName, path: "/",
            statusCode: 200, requestHeaders: headers, requestBody: Data(),
            responseHeaders: [:], responseBody: Data(),
            mime: "application/octet-stream", durationMS: elapsed, source: "proxy"
        )
        _ = try? store.traffic.record(exchange)
        anchor(host: serverName, url: nil, method: "CONNECT", status: 200)
    }

    // MARK: MITM (TLS termination)

    static func setSocketTimeout(_ fd: Int, seconds: Int = 30) {
        #if canImport(Darwin) || canImport(Glibc)
        var timeout = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(Int32(fd), SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(Int32(fd), SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        #endif
    }

    /// Bidirectional copy on GCD threads: blocking `recv` must never occupy a Swift
    /// cooperative-pool thread, or a few dozen browser tunnels starve the engine.
    private func pump(client: Int, upstream: Int, sniffer: SNIBox?) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let group = DispatchGroup()
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                var sniffed = Data()
                while true {
                    let chunk = SocketIO.read(client, maxBytes: 32_768)
                    if chunk.isEmpty { break }
                    if let sniffer, sniffer.value == nil {
                        sniffed.append(chunk)
                        if let name = TLSSniffer.serverName(from: sniffed) { sniffer.set(name) }
                        if sniffed.count > 8_192 { sniffed = Data() }
                    }
                    if !SocketIO.write(upstream, chunk) { break }
                }
                Self.shutdownWrite(upstream)
                group.leave()
            }
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                while true {
                    let chunk = SocketIO.read(upstream, maxBytes: 32_768)
                    if chunk.isEmpty { break }
                    if !SocketIO.write(client, chunk) { break }
                }
                Self.shutdownWrite(client)
                group.leave()
            }
            group.notify(queue: .global()) { continuation.resume() }
        }
    }

    static func isDomain(_ host: String) -> Bool {
        // Skip IP literals: a CA-signed cert for an IP needs iPAddress SANs.
        !host.allSatisfy { $0.isNumber || $0 == "." }
    }

    #if canImport(Security)
    private func handleMITM(fd: Int, host: String, authority: CertificateAuthority) async {
        let established = "HTTP/1.1 200 Connection Established\r\nProxy-Agent: ARTEX-Nova\r\n\r\n"
        guard SocketIO.write(fd, Data(established.utf8)) else { return }

        let material: TLSMaterial
        do {
            material = try await authority.makeIdentity(for: host)
        } catch {
            return
        }
        guard let tunnel = try? SSLTunnel(serverSide: true, fd: Int32(fd), identity: material.identity) else { return }
        do {
            try tunnel.handshake()
        } catch {
            tunnel.close()
            return
        }

        // Keep-alive: handle several requests per tunnel, but never pin a thread forever.
        #if canImport(Darwin)
        var timeout = timeval(tv_sec: 30, tv_usec: 0)
        setsockopt(Int32(fd), SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        #endif

        var served = 0
        while served < 128 {
            guard let request = readTunnelRequest(tunnel) else { break }
            let started = Date()
            let clientClose = (request.headers.first { $0.key.lowercased() == "connection" }?.value.lowercased() ?? "")
                .contains("close")
            let isUpgrade = (request.headers.first { $0.key.lowercased() == "upgrade" }?.value.lowercased() ?? "")
                .contains("websocket")
            if isUpgrade {
                if await handleWebSocket(tunnel: tunnel, request: request, host: host) { break }
            }
            let wantsStream = (request.headers.first { $0.key.lowercased() == "accept" }?.value.lowercased() ?? "")
                .contains("text/event-stream")
                || request.path.lowercased().contains("stream")
                || request.path.lowercased().contains("/events")
            if wantsStream {
                let (status, streamHeaders) = await forwardStreaming(request, host: host, tunnel: tunnel)
                let urlString = "https://\(host)\(request.path.hasPrefix("/") ? "" : "/")\(request.path)"
                let exchange = Exchange(
                    taskID: taskID, sessionID: "proxy-mitm", method: request.method, url: urlString,
                    host: host, path: request.path, statusCode: status,
                    requestHeaders: request.headers, requestBody: request.body,
                    responseHeaders: streamHeaders, responseBody: Data(),
                    mime: "text/event-stream", durationMS: 0, source: "proxy-sse"
                )
                if let exchangeID = try? store.traffic.record(exchange) {
                    var recorded = exchange
                    recorded.id = exchangeID
                    _ = try? ProxyAnalyzer.inspect(exchange: recorded, store: store)
                }
                anchor(host: host, url: urlString, method: request.method, status: status)
                served += 1
                break
            }

            let (status, responseHeaders, body) = await forward(request, host: host)

            var head = "HTTP/1.1 \(status) \(Self.reason(status))\r\n"
            for (key, value) in responseHeaders
            where !["content-length", "transfer-encoding", "connection"].contains(key.lowercased()) {
                head += "\(key): \(value)\r\n"
            }
            head += "Content-Length: \(body.count)\r\n"
            head += "Connection: \(clientClose ? "close" : "keep-alive")\r\n\r\n"
            guard tunnel.write(Data(head.utf8) + body) else { break }

            let urlString = "https://\(host)\(request.path.hasPrefix("/") ? "" : "/")\(request.path)"
            let exchange = Exchange(
                taskID: taskID, sessionID: "proxy-mitm", method: request.method, url: urlString,
                host: host, path: request.path, statusCode: status,
                requestHeaders: request.headers, requestBody: request.body,
                responseHeaders: responseHeaders, responseBody: body,
                mime: responseHeaders.first { $0.key.lowercased() == "content-type" }?.value ?? "",
                durationMS: Int(Date().timeIntervalSince(started) * 1000), source: "proxy-mitm"
            )
            if let exchangeID = try? store.traffic.record(exchange) {
                var recorded = exchange
                recorded.id = exchangeID
                _ = try? ProxyAnalyzer.inspect(exchange: recorded, store: store)
            }
            anchor(host: host, url: urlString, method: request.method, status: status)
            served += 1
            if clientClose { break }
        }
        tunnel.close()
    }

    static func reason(_ status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 201: return "Created"
        case 204: return "No Content"
        case 301: return "Moved Permanently"
        case 302: return "Found"
        case 304: return "Not Modified"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 429: return "Too Many Requests"
        case 500: return "Internal Server Error"
        case 502: return "Bad Gateway"
        case 503: return "Service Unavailable"
        default: return ""
        }
    }

    #if canImport(Security)
    /// WebSocket / Upgrade: relay the handshake and then pump raw frames both ways.
    private func handleWebSocket(tunnel: SSLTunnel, request: TunnelRequest, host: String) async -> Bool {
        guard let upstreamFD = Self.connect(host: host, port: 443) else { return false }
        defer { SocketIO.close(upstreamFD) }
        guard let upstream = try? SSLTunnel(serverSide: false, fd: Int32(upstreamFD), peerHost: host) else { return false }
        do {
            try upstream.handshake()
        } catch {
            FileHandle.standardError.write(Data("[proxy] ws upstream handshake failed: \(error.localizedDescription)\n".utf8))
            upstream.close()
            return false
        }

        var head = "\(request.method) \(request.path) HTTP/1.1\r\n"
        for (key, value) in request.headers {
            head += "\(key): \(value)\r\n"
        }
        head += "\r\n"
        guard upstream.write(Data(head.utf8) + request.body) else {
            upstream.close()
            return false
        }
        guard let responseChunk = upstream.read(), !responseChunk.isEmpty else {
            upstream.close()
            return false
        }
        _ = tunnel.write(responseChunk)

        let status = Self.statusCode(from: responseChunk)
        let exchange = Exchange(
            taskID: taskID, sessionID: "proxy-mitm", method: request.method,
            url: "wss://\(host)\(request.path)", host: host, path: request.path,
            statusCode: status, requestHeaders: request.headers, requestBody: request.body,
            responseHeaders: [:], responseBody: responseChunk,
            mime: "websocket", durationMS: 0, source: "proxy-ws"
        )
        _ = try? store.traffic.record(exchange)
        try? store.activity.log(taskID: taskID, kind: .traffic, title: "WebSocket 透传 \(host)", detail: request.path)

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let group = DispatchGroup()
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                while true {
                    guard let chunk = tunnel.read() else { break }
                    if chunk.isEmpty { usleep(1_000); continue }
                    if !upstream.write(chunk) { break }
                }
                upstream.close()
                group.leave()
            }
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                while true {
                    guard let chunk = upstream.read() else { break }
                    if chunk.isEmpty { usleep(1_000); continue }
                    if !tunnel.write(chunk) { break }
                }
                tunnel.close()
                group.leave()
            }
            group.notify(queue: .global()) { continuation.resume() }
        }
        return true
    }

    #endif

    static func statusCode(from response: Data) -> Int {
        guard let text = String(data: response.prefix(200), encoding: .utf8),
              let line = text.components(separatedBy: "\r\n").first else { return 0 }
        let parts = line.split(separator: " ")
        guard parts.count >= 2 else { return 0 }
        return Int(parts[1]) ?? 0
    }

    #endif

    private struct TunnelRequest {
        var method: String
        var path: String
        var headers: [String: String]
        var body: Data
    }

    /// Reads one request from the decrypted stream. nil means closed or idle timeout.
    private func readTunnelRequest(_ tunnel: SSLTunnel) -> TunnelRequest? {
        var buffer = Data()
        var headerEnd: Range<Data.Index>?
        while buffer.count < 1_048_576 {
            guard let chunk = tunnel.read(), !chunk.isEmpty else { return nil }
            buffer.append(chunk)
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                headerEnd = end
                let headerText = String(data: buffer[..<end.lowerBound], encoding: .utf8) ?? ""
                let contentLength = headerText.components(separatedBy: "\r\n").compactMap { line -> Int? in
                    let parts = line.split(separator: ":", maxSplits: 1)
                    guard parts.count == 2,
                          parts[0].lowercased().trimmingCharacters(in: .whitespaces) == "content-length" else { return nil }
                    return Int(parts[1].trimmingCharacters(in: .whitespaces))
                }.first ?? 0
                if buffer.count >= end.upperBound + contentLength { break }
            }
        }
        guard let headerEnd else { return nil }
        let headerText = String(data: buffer[..<headerEnd.lowerBound], encoding: .utf8) ?? ""
        let lines = headerText.components(separatedBy: "\r\n")
        let parts = (lines.first ?? "").split(separator: " ")
        guard parts.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[String(line[..<colon]).trimmingCharacters(in: .whitespaces)] =
                String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        }
        return TunnelRequest(
            method: String(parts[0]), path: String(parts[1]),
            headers: headers, body: Data(buffer[headerEnd.upperBound...])
        )
    }

    #if canImport(Security)
    /// Server-sent events: relay headers immediately, then copy the stream until it
    /// ends or the client goes away. A buffered fetch would hang the whole tunnel.
    private func forwardStreaming(_ request: TunnelRequest, host: String, tunnel: SSLTunnel) async -> (Int, [String: String]) {
        let urlString = "https://\(host)\(request.path.hasPrefix("/") ? "" : "/")\(request.path)"
        guard let url = URL(string: urlString) else { return (502, [:]) }
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = request.method
        urlRequest.timeoutInterval = 0 // no timeout for streams
        let dropped: Set<String> = ["host", "connection", "content-length", "proxy-connection"]
        for (key, value) in request.headers where !dropped.contains(key.lowercased()) {
            urlRequest.setValue(value, forHTTPHeaderField: key)
        }
        do {
            let (bytes, response) = try await URLSession.shared.bytes(for: urlRequest)
            let http = response as? HTTPURLResponse
            let status = http?.statusCode ?? 0
            var headers: [String: String] = [:]
            if let all = http?.allHeaderFields {
                for (key, value) in all { headers["\(key)"] = "\(value)" }
            }
            if status == 0 || (status >= 400 && !headers.values.contains { $0.contains("event-stream") }) {
                // Not a stream: fall back to a buffered read.
                var body = Data()
                for try await byte in bytes {
                    body.append(byte)
                    if body.count > 2_000_000 { break }
                }
                var head = "HTTP/1.1 \(status) \(Self.reason(status))\r\n"
                for (key, value) in headers where !["content-length", "transfer-encoding", "connection"].contains(key.lowercased()) {
                    head += "\(key): \(value)\r\n"
                }
                head += "Content-Length: \(body.count)\r\nConnection: keep-alive\r\n\r\n"
                _ = tunnel.write(Data(head.utf8) + body)
                return (status, headers)
            }

            var head = "HTTP/1.1 \(status) \(Self.reason(status))\r\n"
            for (key, value) in headers where !["content-length", "transfer-encoding", "connection"].contains(key.lowercased()) {
                head += "\(key): \(value)\r\n"
            }
            head += "Connection: keep-alive\r\n\r\n"
            guard tunnel.write(Data(head.utf8)) else { return (status, headers) }

            var buffer = Data()
            for try await line in bytes.lines {
                buffer.append(Data((line + "\n").utf8))
                if buffer.count >= 2_048 {
                    if !tunnel.write(buffer) { break }
                    buffer.removeAll(keepingCapacity: true)
                }
            }
            if !buffer.isEmpty { _ = tunnel.write(buffer) }
            return (status, headers)
        } catch {
            _ = tunnel.write(Data("HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8))
            return (502, [:])
        }
    }

    #endif

    private func forward(_ request: TunnelRequest, host: String) async -> (Int, [String: String], Data) {
        let urlString = "https://\(host)\(request.path.hasPrefix("/") ? "" : "/")\(request.path)"
        guard let url = URL(string: urlString) else { return (502, [:], Data()) }
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = request.method
        urlRequest.timeoutInterval = 30
        urlRequest.httpBody = request.body.isEmpty ? nil : request.body
        let dropped: Set<String> = ["host", "connection", "content-length", "accept-encoding", "proxy-connection"]
        for (key, value) in request.headers where !dropped.contains(key.lowercased()) {
            urlRequest.setValue(value, forHTTPHeaderField: key)
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: urlRequest)
            let http = response as? HTTPURLResponse
            var headers: [String: String] = [:]
            if let all = http?.allHeaderFields {
                for (key, value) in all { headers["\(key)"] = "\(value)" }
            }
            return (http?.statusCode ?? 0, headers, data)
        } catch {
            return (502, [:], Data())
        }
    }

    // MARK: Plain HTTP

    private func handlePlain(fd: Int, request: HTTPRequest) async {
        // Absolute-form target: "GET http://host/path HTTP/1.1"
        guard let url = URL(string: request.path), let host = url.host else {
            _ = SocketIO.write(fd, Data("HTTP/1.1 400 Bad Request\r\n\r\n".utf8))
            return
        }
        let port = UInt16(url.port ?? (url.scheme == "https" ? 443 : 80))
        guard let upstream = Self.connect(host: host, port: port) else {
            _ = SocketIO.write(fd, Data("HTTP/1.1 502 Bad Gateway\r\n\r\n".utf8))
            return
        }
        defer { SocketIO.close(upstream) }

        var headers = request.headers
        headers.removeValue(forKey: "proxy-connection")
        headers["connection"] = "close"
        headers["host"] = url.port.map { "\(host):\($0)" } ?? host

        var head = "\(request.method) \(url.path.isEmpty ? "/" : url.path)\(url.query.map { "?\($0)" } ?? "") HTTP/1.1\r\n"
        for (key, value) in headers.sorted(by: { $0.key < $1.key }) {
            head += "\(key): \(value)\r\n"
        }
        head += "\r\n"
        var payload = Data(head.utf8)
        payload.append(request.body)
        guard SocketIO.write(upstream, payload) else { return }

        let started = Date()
        var response = Data()
        while true {
            let chunk = SocketIO.read(upstream, maxBytes: 65_536)
            if chunk.isEmpty { break }
            response.append(chunk)
            if response.count > 4_000_000 { break }
        }
        let elapsed = Int(Date().timeIntervalSince(started) * 1000)
        SocketIO.write(fd, response)

        let (status, responseHeaders, rawBody) = Self.parseResponse(response)
        let isChunked = (responseHeaders.first { $0.key.lowercased() == "transfer-encoding" }?.value ?? "")
            .lowercased().contains("chunked")
        let body = isChunked ? ProxyPayload.dechunk(rawBody) : rawBody
        let exchange = Exchange(
            taskID: taskID, sessionID: "proxy", method: request.method,
            url: request.path, host: host, path: url.path.isEmpty ? "/" : url.path,
            statusCode: status, requestHeaders: headers, requestBody: request.body,
            responseHeaders: responseHeaders, responseBody: body,
            mime: responseHeaders.first { $0.key.lowercased() == "content-type" }?.value ?? "",
            durationMS: elapsed, source: "proxy"
        )
        if let exchangeID = try? store.traffic.record(exchange) {
            var recorded = exchange
            recorded.id = exchangeID
            _ = try? ProxyAnalyzer.inspect(exchange: recorded, store: store)
        }
        anchor(host: host, url: request.path, method: request.method, status: status)
    }

    /// Proxy traffic feeds the asset graph: host → service, path → endpoint.
    private func anchor(host: String, url: String?, method: String, status: Int) {
        guard let taskID, let intentID else { return }
        let service = Asset(
            type: .service, domain: host, url: "https://\(host)/", serviceType: "http",
            statusCode: status, taskIDs: [taskID]
        )
        if let assetID = try? store.graph.upsertAsset(service) {
            try? store.graph.anchor(nodeID: intentID, assetID: assetID)
        }
        if let url, let parsed = URL(string: url), !parsed.path.isEmpty, parsed.path != "/" {
            let endpoint = Asset(
                type: .endpoint, domain: host, url: url, method: method,
                statusCode: status, taskIDs: [taskID]
            )
            if let endpointID = try? store.graph.upsertAsset(endpoint) {
                try? store.graph.anchor(nodeID: intentID, assetID: endpointID)
            }
        }
        try? store.activity.log(taskID: taskID, kind: .traffic, title: "代理录制 \(method) \(host)", detail: url ?? "")
    }

    // MARK: Socket helpers

    static func connect(host: String, port: UInt16) -> Int? {
        #if canImport(Darwin) || canImport(Glibc)
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        #if canImport(Darwin)
        hints.ai_socktype = SOCK_STREAM
        #else
        hints.ai_socktype = Int32(SOCK_STREAM.rawValue)
        #endif
        var result: UnsafeMutablePointer<addrinfo>?
        let status = getaddrinfo(host, String(port), &hints, &result)
        guard status == 0, let head = result else { return nil }
        defer { freeaddrinfo(head) }

        var pointer: UnsafeMutablePointer<addrinfo>? = head
        while let current = pointer {
            let fd = socket(current.pointee.ai_family, current.pointee.ai_socktype, current.pointee.ai_protocol)
            if fd >= 0 {
                #if canImport(Darwin)
                let connected = Darwin.connect(fd, current.pointee.ai_addr, current.pointee.ai_addrlen) == 0
                if connected { return Int(fd) }
                _ = Darwin.close(fd)
                #else
                let connected = Glibc.connect(fd, current.pointee.ai_addr, current.pointee.ai_addrlen) == 0
                if connected { return Int(fd) }
                _ = Glibc.close(fd)
                #endif
            }
            pointer = current.pointee.ai_next
        }
        return nil
        #elseif os(Windows)
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_STREAM
        var result: UnsafeMutablePointer<addrinfo>?
        let portText = String(port)
        let status = host.withCString { hostPointer in
            portText.withCString { portPointer in
                getaddrinfo(hostPointer, portPointer, &hints, &result)
            }
        }
        guard status == 0, let head = result else { return nil }
        defer { freeaddrinfo(head) }
        var pointer: UnsafeMutablePointer<addrinfo>? = head
        while let current = pointer {
            let handle = socket(current.pointee.ai_family, current.pointee.ai_socktype, current.pointee.ai_protocol)
            if handle != INVALID_SOCKET {
                let nameLength = Int32(current.pointee.ai_addrlen)
                if WinSDK.connect(handle, current.pointee.ai_addr, nameLength) == 0 {
                    return Int(handle)
                }
                closesocket(handle)
            }
            pointer = current.pointee.ai_next
        }
        return nil
        #else
        return nil
        #endif
    }

    static func shutdownWrite(_ fd: Int) {
        #if canImport(Darwin) || canImport(Glibc)
        shutdown(Int32(fd), Int32(SHUT_WR))
        #elseif os(Windows)
        _ = WinSDK.shutdown(SOCKET(fd), SD_SEND)
        #endif
    }

    static func parseResponse(_ data: Data) -> (Int, [String: String], Data) {
        guard let headerEnd = data.range(of: Data("\r\n\r\n".utf8)) else { return (0, [:], data) }
        let headerText = String(data: data[..<headerEnd.lowerBound], encoding: .utf8) ?? ""
        let lines = headerText.components(separatedBy: "\r\n")
        var status = 0
        if let first = lines.first {
            let parts = first.split(separator: " ")
            if parts.count >= 2 { status = Int(parts[1]) ?? 0 }
        }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[String(line[..<colon]).trimmingCharacters(in: .whitespaces)] =
                String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        }
        return (status, headers, Data(data[headerEnd.upperBound...]))
    }
}

// MARK: - Payload helpers

public enum ProxyPayload {
    /// Decode Transfer-Encoding: chunked so the evidence store holds the payload,
    /// not the framing bytes.
    public static func dechunk(_ data: Data) -> Data {
        let bytes = [UInt8](data)
        var out = Data()
        var index = 0
        while index < bytes.count {
            var lineEnd = index
            while lineEnd + 1 < bytes.count, !(bytes[lineEnd] == 0x0d && bytes[lineEnd + 1] == 0x0a) {
                lineEnd += 1
            }
            guard lineEnd + 1 < bytes.count else { break }
            let line = String(bytes: bytes[index..<lineEnd], encoding: .utf8) ?? ""
            let sizeText = line.split(separator: ";").first.map(String.init) ?? line
            guard let size = Int(sizeText.trimmingCharacters(in: .whitespaces), radix: 16), size > 0 else { break }
            let start = lineEnd + 2
            let end = min(start + size, bytes.count)
            guard start <= end else { break }
            out.append(Data(bytes[start..<end]))
            index = end + 2
        }
        return out
    }
}

// MARK: - SNI extraction

final class SNIBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: String?
    var value: String? {
        lock.lock(); defer { lock.unlock() }
        return stored
    }
    func set(_ value: String) {
        lock.lock(); stored = value; lock.unlock()
    }
}

/// Extracts the server_name from a TLS ClientHello without decrypting anything.
public enum TLSSniffer {
    public static func serverName(from data: Data) -> String? {
        let bytes = [UInt8](data)
        guard bytes.count > 5 else { return nil }
        // TLS record: type=22 (handshake), version(2), length(2)
        guard bytes[0] == 0x16 else { return nil }
        let recordLength = Int(bytes[3]) << 8 | Int(bytes[4])
        guard bytes.count >= 5 + recordLength else { return nil }
        var index = 5
        guard bytes[index] == 0x01 else { return nil } // ClientHello
        index += 1
        guard index + 3 <= bytes.count else { return nil }
        let helloLength = Int(bytes[index]) << 16 | Int(bytes[index + 1]) << 8 | Int(bytes[index + 2])
        index += 3
        let helloEnd = min(index + helloLength, bytes.count)
        guard index + 2 + 32 <= helloEnd else { return nil }
        index += 2 + 32 // version + random
        guard index < helloEnd else { return nil }
        let sessionIDLength = Int(bytes[index]); index += 1 + sessionIDLength
        guard index + 2 <= helloEnd else { return nil }
        let cipherLength = Int(bytes[index]) << 8 | Int(bytes[index + 1]); index += 2 + cipherLength
        guard index < helloEnd else { return nil }
        let compressionLength = Int(bytes[index]); index += 1 + compressionLength
        guard index + 2 <= helloEnd else { return nil }
        let extensionsLength = Int(bytes[index]) << 8 | Int(bytes[index + 1]); index += 2
        let extensionsEnd = min(index + extensionsLength, helloEnd)

        while index + 4 <= extensionsEnd {
            let type = Int(bytes[index]) << 8 | Int(bytes[index + 1])
            let length = Int(bytes[index + 2]) << 8 | Int(bytes[index + 3])
            index += 4
            guard index + length <= extensionsEnd else { return nil }
            if type == 0x0000 { // server_name
                var cursor = index + 2 // skip list length
                guard cursor + 3 <= index + length else { return nil }
                let nameType = bytes[cursor]
                let nameLength = Int(bytes[cursor + 1]) << 8 | Int(bytes[cursor + 2])
                cursor += 3
                guard nameType == 0, cursor + nameLength <= index + length else { return nil }
                return String(bytes: bytes[cursor..<(cursor + nameLength)], encoding: .utf8)
            }
            index += length
        }
        return nil
    }
}
