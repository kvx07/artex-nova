import Foundation
import Security

#if canImport(Network) && canImport(Security)
import Network

/// Minimal TLS server that proves the CA → SecIdentity → TLS termination chain:
/// a real client (curl/openssl) completes a handshake against a certificate we
/// signed, then gets an HTTP response over the encrypted channel.
///
/// This is the last piece before the recording proxy can decrypt CONNECT traffic:
/// the CONNECT handler will build an identity per host and hand it to the same
/// TLS options used here.
public final class TLSTerminationServer: @unchecked Sendable {
    public enum ServerError: Error, LocalizedError {
        case identity(String)
        case listener(String)

        public var errorDescription: String? {
            switch self {
            case .identity(let message): return "sec_identity 构造失败：\(message)"
            case .listener(let message): return "TLS 监听失败：\(message)"
            }
        }
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "nova.tls.server")
    public private(set) var port: UInt16
    private var requests = 0

    public init(identity: SecIdentity, port requestedPort: UInt16 = 9443) throws {
        guard let secIdentity = sec_identity_create(identity) else {
            throw ServerError.identity("sec_identity_create 返回 nil")
        }
        let tlsOptions = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tlsOptions.securityProtocolOptions, secIdentity)
        sec_protocol_options_set_min_tls_protocol_version(tlsOptions.securityProtocolOptions, .TLSv12)
        let parameters = NWParameters(tls: tlsOptions, tcp: NWProtocolTCP.Options())

        do {
            self.listener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: requestedPort) ?? 9443)
        } catch {
            throw ServerError.listener(error.localizedDescription)
        }
        self.port = requestedPort
    }

    public func start() {
        listener.stateUpdateHandler = { state in
            if case .ready = state, let boundPort = self.listener.port?.rawValue {
                self.port = boundPort
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection)
        }
        listener.start(queue: queue)
    }

    public func stop() {
        listener.cancel()
    }

    public var servedRequests: Int {
        queue.sync { requests }
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, _, error in
            guard let self else { return }
            if let error {
                connection.cancel()
                _ = error
                return
            }
            let requestLine = data.flatMap { String(data: $0.prefix(200), encoding: .utf8) }?
                .components(separatedBy: "\r\n").first ?? ""
            self.requests += 1
            let body = """
            ARTEX Nova TLS termination OK
            request: \(requestLine)
            server: ARTEX Nova CA (ECDSA P-256)
            """
            let response = """
            HTTP/1.1 200 OK\r
            Content-Type: text/plain; charset=utf-8\r
            Content-Length: \(body.utf8.count)\r
            Connection: close\r
            \r
            \(body)
            """
            connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in
                connection.cancel()
            })
        }
    }
}

#endif
