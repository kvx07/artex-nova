import Foundation

#if canImport(Security)
import Security

/// TLS server over SSLContext — the exact path a CONNECT proxy needs, since the
/// socket is already accepted before we know the target host.
public final class SSLProbeServer: @unchecked Sendable {
    private let listener: SocketListener
    private let identity: SecIdentity
    public private(set) var port: UInt16
    private let queue = DispatchQueue(label: "nova.ssl.probe", attributes: .concurrent)

    public init(port: UInt16 = 9444, identity: SecIdentity) throws {
        self.listener = try SocketListener(port: port)
        self.identity = identity
        self.port = listener.port
    }

    public func start() {
        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            while let fd = self.listener.accept() {
                Task.detached(priority: .userInitiated) { [weak self] in
                    self?.handle(fd)
                }
            }
        }
    }

    public func stop() {
        listener.close()
    }

    private func handle(_ fd: Int) {
        defer { SocketIO.close(fd) }
        do {
            let tunnel = try SSLTunnel(serverSide: true, fd: Int32(fd), identity: identity)
            try tunnel.handshake()
            var request = Data()
            var attempts = 0
            while request.count < 65_536 && attempts < 50 {
                guard let chunk = tunnel.read() else { break }
                if chunk.isEmpty { break }
                request.append(chunk)
                if request.range(of: Data("\r\n\r\n".utf8)) != nil { break }
                attempts += 1
            }
            let line = String(data: request.prefix(200), encoding: .utf8)?
                .components(separatedBy: "\r\n").first ?? ""
            let body = "ARTEX Nova SSLContext MITM OK\nrequest: \(line)\n"
            let response = """
            HTTP/1.1 200 OK\r
            Content-Type: text/plain; charset=utf-8\r
            Content-Length: \(body.utf8.count)\r
            Connection: close\r
            \r
            \(body)
            """
            _ = tunnel.write(Data(response.utf8))
            tunnel.close()
        } catch {
            try? storelessLog("TLS probe handshake failed: \(error.localizedDescription)")
        }
    }

    private func storelessLog(_ message: String) throws {
        // Probe server has no Store; write to stderr so CLI users see failures.
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
}

#else

public final class SSLProbeServer: @unchecked Sendable {
    public private(set) var port: UInt16 = 0
    public init(port: UInt16 = 9444, identity: AnyObject) throws {
        throw SSLTunnelError.create("当前平台没有 SSLContext，探测服务不可用")
    }
    public func start() {}
    public func stop() {}
}

#endif
