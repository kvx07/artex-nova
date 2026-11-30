import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

// MARK: - Minimal HTTP/1.1 server
//
// Deliberately dependency-free: a blocking accept loop plus one task per connection.
// Bound to 127.0.0.1 only, authenticated by a bearer token. This is the seam a
// Windows front-end (WinUI/Tauri) talks to instead of re-implementing the engine.
//
// Socket handles are `Int` on every platform so the Windows `SOCKET` (UInt_PTR)
// fits without truncation.

public struct HTTPRequest: Sendable {
    public var method: String
    public var path: String
    public var query: [String: String]
    public var headers: [String: String]
    public var body: Data

    public func jsonBody() -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
    }
}

public struct HTTPResponse: Sendable {
    public var status: Int
    public var contentType: String
    public var body: Data

    public init(status: Int = 200, contentType: String = "application/json; charset=utf-8", body: Data = Data()) {
        self.status = status
        self.contentType = contentType
        self.body = body
    }

    public static func json(_ object: Any, status: Int = 200) -> HTTPResponse {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
        return HTTPResponse(status: status, body: data)
    }

    public static func text(_ text: String, contentType: String = "text/markdown; charset=utf-8", status: Int = 200) -> HTTPResponse {
        HTTPResponse(status: status, contentType: contentType, body: Data(text.utf8))
    }

    public static func error(_ message: String, status: Int = 400) -> HTTPResponse {
        .json(["error": message], status: status)
    }
}

public enum NovaServerError: Error, LocalizedError {
    case socket(String)
    case bind(String)
    case listen(String)
    case unsupportedPlatform

    public var errorDescription: String? {
        switch self {
        case .socket(let message): return "socket 创建失败: \(message)"
        case .bind(let message): return "端口绑定失败: \(message)"
        case .listen(let message): return "listen 失败: \(message)"
        case .unsupportedPlatform: return "当前平台尚未实现 socket 监听器"
        }
    }
}

// MARK: - Listeners

#if os(Windows)

import WinSDK

enum WinsockRuntime {
    private static let lock = NSLock()
    private static var started = false

    static func ensure() throws {
        lock.lock()
        defer { lock.unlock() }
        if started { return }
        var data = WSADATA()
        guard WSAStartup(0x0202, &data) == 0 else {
            throw NovaServerError.socket("WSAStartup failed")
        }
        started = true
    }
}

/// Winsock listener. Loopback only. The bound port is read back with getsockname
/// so a request for port 0 reports the ephemeral port the tests connect to.
final class SocketListener: @unchecked Sendable {
    private(set) var fd: Int
    let port: UInt16

    init(port requestedPort: UInt16) throws {
        try WinsockRuntime.ensure()
        let handle = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP.rawValue)
        guard handle != INVALID_SOCKET else {
            throw NovaServerError.socket("socket() failed")
        }
        var address = sockaddr_in()
        address.sin_family = ADDRESS_FAMILY(AF_INET)
        address.sin_port = requestedPort.bigEndian
        address.sin_addr.S_un.S_addr = "127.0.0.1".withCString { inet_addr($0) }
        let bindResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                bind(handle, sockaddrPointer, Int32(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            closesocket(handle)
            throw NovaServerError.bind("127.0.0.1:\(requestedPort)")
        }
        guard listen(handle, 16) == 0 else {
            closesocket(handle)
            throw NovaServerError.listen("listen() failed")
        }
        var actual = sockaddr_in()
        var length = Int32(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &actual) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                getsockname(handle, sockaddrPointer, &length)
            }
        }
        self.fd = Int(handle)
        self.port = named == 0 ? UInt16(bigEndian: actual.sin_port) : requestedPort
    }

    func accept() -> Int? {
        let client = WinSDK.accept(SOCKET(fd), nil, nil)
        return client == INVALID_SOCKET ? nil : Int(client)
    }

    static func closeDescriptor(_ fd: Int) {
        closesocket(SOCKET(fd))
    }

    func close() {
        SocketListener.closeDescriptor(fd)
    }
}

#elseif canImport(Darwin) || canImport(Glibc)

final class SocketListener: @unchecked Sendable {
    private(set) var fd: Int
    let port: UInt16

    init(port requestedPort: UInt16) throws {
        #if canImport(Darwin)
        let streamType: Int32 = SOCK_STREAM
        #else
        let streamType = Int32(SOCK_STREAM.rawValue)
        #endif
        let socketFD = socket(AF_INET, streamType, 0)
        guard socketFD >= 0 else {
            throw NovaServerError.socket(String(cString: strerror(errno)))
        }
        var yes: Int32 = 1
        setsockopt(socketFD, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_in()
        #if canImport(Darwin)
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        #endif
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = requestedPort.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")

        let bindResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                bind(socketFD, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            let message = String(cString: strerror(errno))
            SocketListener.closeDescriptor(Int(socketFD))
            throw NovaServerError.bind("127.0.0.1:\(requestedPort) — \(message)")
        }
        guard listen(socketFD, 16) == 0 else {
            let message = String(cString: strerror(errno))
            SocketListener.closeDescriptor(Int(socketFD))
            throw NovaServerError.listen(message)
        }

        var actual = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &actual) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                getsockname(socketFD, sockaddrPointer, &length)
            }
        }
        self.fd = Int(socketFD)
        self.port = actual.sin_port.bigEndian
    }

    func accept() -> Int? {
        while true {
            #if canImport(Darwin)
            let client = Darwin.accept(Int32(fd), nil, nil)
            #else
            let client = Glibc.accept(Int32(fd), nil, nil)
            #endif
            if client >= 0 { return Int(client) }
            if errno == EINTR { continue }
            return nil
        }
    }

    static func closeDescriptor(_ fd: Int) {
        #if canImport(Darwin)
        _ = Darwin.close(Int32(fd))
        #else
        _ = Glibc.close(Int32(fd))
        #endif
    }

    func close() {
        SocketListener.closeDescriptor(fd)
    }
}

#else

final class SocketListener: @unchecked Sendable {
    let fd: Int = -1
    let port: UInt16 = 0
    init(port: UInt16) throws { throw NovaServerError.unsupportedPlatform }
    func accept() -> Int? { nil }
    func close() {}
    static func closeDescriptor(_ fd: Int) {}
}

#endif

// MARK: - Connection IO

enum SocketIO {
    static func read(_ fd: Int, maxBytes: Int = 65_536) -> Data {
        var buffer = [UInt8](repeating: 0, count: maxBytes)
        let count: Int = buffer.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return -1 }
            #if os(Windows)
            return Int(recv(SOCKET(fd), base.assumingMemoryBound(to: CChar.self), Int32(maxBytes), 0))
            #elseif canImport(Darwin) || canImport(Glibc)
            return recv(Int32(fd), base, maxBytes, 0)
            #else
            return -1
            #endif
        }
        guard count > 0 else { return Data() }
        return Data(buffer[0..<count])
    }

    @discardableResult
    static func write(_ fd: Int, _ data: Data) -> Bool {
        var sent = 0
        let total = data.count
        return data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return true }
            while sent < total {
                let count: Int = {
                    #if os(Windows)
                    return Int(send(SOCKET(fd), base.advanced(by: sent).assumingMemoryBound(to: CChar.self), Int32(total - sent), 0))
                    #elseif canImport(Darwin) || canImport(Glibc)
                    return send(Int32(fd), base.advanced(by: sent), total - sent, 0)
                    #else
                    return -1
                    #endif
                }()
                if count <= 0 {
                    #if !os(Windows)
                    if errno == EINTR { continue }
                    #endif
                    return false
                }
                sent += count
            }
            return true
        }
    }

    static func close(_ fd: Int) {
        SocketListener.closeDescriptor(fd)
    }
}

// MARK: - Request parsing

enum HTTPParser {
    static func parse(_ fd: Int) -> HTTPRequest? {
        var raw = Data()
        var headerEnd: Range<Data.Index>?
        while headerEnd == nil {
            let chunk = SocketIO.read(fd)
            if chunk.isEmpty { return nil }
            raw.append(chunk)
            headerEnd = raw.range(of: Data("\r\n\r\n".utf8))
            if raw.count > 65_536 { return nil }
        }
        guard let headerEnd else { return nil }
        let headerText = String(data: raw[..<headerEnd.lowerBound], encoding: .utf8) ?? ""
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        let method = String(parts[0])
        let target = String(parts[1])

        var path = target
        var query: [String: String] = [:]
        if let question = target.firstIndex(of: "?") {
            path = String(target[..<question])
            let queryString = String(target[target.index(after: question)...])
            for pair in queryString.split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1)
                if kv.count == 2 {
                    query[String(kv[0])] = String(kv[1]).removingPercentEncoding ?? String(kv[1])
                }
            }
        }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }

        var body = Data(raw[headerEnd.upperBound...])
        if let lengthText = headers["content-length"], let length = Int(lengthText), length > 0 {
            // HAR uploads need more room than a JSON command.
            let limit = min(length, 8_388_608)
            while body.count < limit {
                let chunk = SocketIO.read(fd)
                if chunk.isEmpty { break }
                body.append(chunk)
            }
            if body.count > limit { body = body.prefix(limit) }
        }

        return HTTPRequest(method: method, path: path, query: query, headers: headers, body: body)
    }
}

// MARK: - Server

public actor NovaServer {
    public let store: Store
    public let engine: Engine
    public let token: String
    private let listener: SocketListener
    private let api: NovaAPI

    public init(store: Store, engine: Engine, port: UInt16 = 8788, token: String) throws {
        self.store = store
        self.engine = engine
        self.token = token
        self.listener = try SocketListener(port: port)
        self.api = NovaAPI(store: store, engine: engine)
    }

    public var port: UInt16 { listener.port }

    public func start() {
        #if canImport(Darwin)
        signal(SIGPIPE, SIG_IGN)
        #endif
        let listener = self.listener
        let api = self.api
        let token = self.token
        Task.detached(priority: .userInitiated) {
            while true {
                guard let fd = listener.accept() else { continue }
                Task.detached(priority: .userInitiated) {
                    await NovaServer.serve(fd: fd, api: api, token: token)
                }
            }
        }
    }

    static func serve(fd: Int, api: NovaAPI, token: String) async {
        defer { SocketIO.close(fd) }
        guard let request = HTTPParser.parse(fd) else { return }

        // The operator page is a static shell with no data. Every API route below
        // still requires the bearer token, including /health.
        if request.method.uppercased() == "GET", request.path == "/" || request.path == "/console" {
            writeResponse(fd, .text(OperatorConsole.html, contentType: "text/html; charset=utf-8"))
            return
        }

        // Bearer token is required on every route, including /health.
        let provided = (request.headers["authorization"] ?? "")
            .replacingOccurrences(of: "Bearer ", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard !token.isEmpty, provided == token else {
            writeResponse(fd, .error("unauthorized", status: 401))
            return
        }

        if request.path == "/api/events" {
            await streamEvents(fd, api: api)
            return
        }

        let response = await api.handle(request)
        writeResponse(fd, response)
    }

    static func writeResponse(_ fd: Int, _ response: HTTPResponse) {
        var head = "HTTP/1.1 \(response.status) \(reason(response.status))\r\n"
        head += "Content-Type: \(response.contentType)\r\n"
        head += "Content-Length: \(response.body.count)\r\n"
        head += "Connection: close\r\n"
        head += "Cache-Control: no-store\r\n\r\n"
        var data = Data(head.utf8)
        data.append(response.body)
        SocketIO.write(fd, data)
    }

    static func reason(_ status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 201: return "Created"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 409: return "Conflict"
        case 500: return "Internal Server Error"
        default: return "Unknown"
        }
    }

    static func streamEvents(_ fd: Int, api: NovaAPI) async {
        var head = "HTTP/1.1 200 OK\r\n"
        head += "Content-Type: text/event-stream; charset=utf-8\r\n"
        head += "Cache-Control: no-cache\r\n"
        head += "Connection: keep-alive\r\n\r\n"
        guard SocketIO.write(fd, Data(head.utf8)) else { return }

        let stream = await api.engine.events()
        for await event in stream {
            let payload = NovaAPI.encode(event)
            if !SocketIO.write(fd, Data("data: \(payload)\n\n".utf8)) { break }
        }
    }

    // MARK: Token

    public static func loadOrCreateToken() -> String {
        let file = Paths.appSupport().appendingPathComponent("api-token")
        if let existing = try? String(contentsOf: file, encoding: .utf8) {
            let trimmed = existing.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count >= 16 { return trimmed }
        }
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        try? token.write(to: file, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        return token
    }
}
