import Foundation

#if canImport(Security)
import Security

#if canImport(Darwin)
import Darwin
#endif

// MARK: - SSLContext tunnel
//
// Network.framework cannot upgrade an already-accepted socket to a TLS server,
// which is exactly what a CONNECT proxy must do. SSLContext can: it owns the
// handshake on a plain fd with caller-provided IO. Deprecated but still shipped.

public enum SSLTunnelError: Error, LocalizedError {
    case create(String)
    case handshake(String)

    public var errorDescription: String? {
        switch self {
        case .create(let message): return "SSLContext 创建失败：\(message)"
        case .handshake(let message): return "TLS 握手失败：\(message)"
        }
    }
}

final class SSLConnBox: @unchecked Sendable {
    let fd: Int32
    init(fd: Int32) { self.fd = fd }
}

private func sslReadCallback(
    _ connection: UnsafeRawPointer,
    _ data: UnsafeMutableRawPointer,
    _ length: UnsafeMutablePointer<Int>
) -> OSStatus {
    let box = Unmanaged<SSLConnBox>.fromOpaque(connection).takeUnretainedValue()
    let want = length.pointee
    #if canImport(Darwin)
    let count = Darwin.read(box.fd, data, want)
    #else
    let count = Glibc.read(box.fd, data, want)
    #endif
    if count > 0 {
        length.pointee = count
        return noErr
    }
    if count == 0 {
        length.pointee = 0
        return errSSLClosedGraceful
    }
    if errno == EAGAIN || errno == EWOULDBLOCK {
        length.pointee = 0
        return errSSLWouldBlock
    }
    return errSSLClosedAbort
}

private func sslWriteCallback(
    _ connection: UnsafeRawPointer,
    _ data: UnsafeRawPointer,
    _ length: UnsafeMutablePointer<Int>
) -> OSStatus {
    let box = Unmanaged<SSLConnBox>.fromOpaque(connection).takeUnretainedValue()
    let want = length.pointee
    var sent = 0
    while sent < want {
        #if canImport(Darwin)
        let count = Darwin.write(box.fd, data.advanced(by: sent), want - sent)
        #else
        let count = Glibc.write(box.fd, data.advanced(by: sent), want - sent)
        #endif
        if count > 0 {
            sent += count
            continue
        }
        if count < 0 && errno == EINTR { continue }
        if count < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) {
            length.pointee = sent
            return errSSLWouldBlock
        }
        return errSSLClosedAbort
    }
    length.pointee = sent
    return noErr
}

/// One TLS session over an existing fd, server or client side.
public final class SSLTunnel: @unchecked Sendable {
    private let context: SSLContext
    private let box: SSLConnBox
    private var closed = false

    public init(serverSide: Bool, fd: Int32, identity: SecIdentity? = nil, peerHost: String? = nil) throws {
        guard let context = SSLCreateContext(nil, serverSide ? .serverSide : .clientSide, .streamType) else {
            throw SSLTunnelError.create("SSLCreateContext 返回 nil")
        }
        self.context = context
        self.box = SSLConnBox(fd: fd)
        SSLSetIOFuncs(context, sslReadCallback, sslWriteCallback)
        SSLSetConnection(context, Unmanaged.passUnretained(box).toOpaque())
        SSLSetSessionOption(context, .breakOnServerAuth, false)
        if let identity {
            SSLSetCertificate(context, [identity] as CFArray)
        }
        if let peerHost {
            peerHost.withCString { pointer in
                _ = SSLSetPeerDomainName(context, pointer, strlen(pointer))
            }
        }
    }

    public func handshake() throws {
        var status = SSLHandshake(context)
        var attempts = 0
        while status == errSSLWouldBlock && attempts < 100_000 {
            status = SSLHandshake(context)
            attempts += 1
        }
        guard status == noErr else {
            throw SSLTunnelError.handshake("status=\(status)")
        }
    }

    /// Returns nil on close, empty Data when the peer had nothing to read yet.
    public func read(maxLength: Int = 65_536) -> Data? {
        var buffer = [UInt8](repeating: 0, count: maxLength)
        var processed = 0
        let status = SSLRead(context, &buffer, maxLength, &processed)
        if status == errSSLClosedGraceful || status == errSSLClosedNoNotify {
            return nil
        }
        if status == errSSLWouldBlock || status == noErr {
            return Data(buffer[0..<processed])
        }
        return nil
    }

    @discardableResult
    public func write(_ data: Data) -> Bool {
        var sent = 0
        return data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return true }
            while sent < data.count {
                var processed = 0
                let status = SSLWrite(context, base.advanced(by: sent), data.count - sent, &processed)
                sent += processed
                if status == noErr { continue }
                if status == errSSLWouldBlock {
                    if processed == 0 {
                        // Let the TLS layer drain, then retry a bounded number of times.
                        var retries = 0
                        while retries < 1_000 {
                            var probe = 0
                            let probeStatus = SSLWrite(context, base.advanced(by: sent), data.count - sent, &probe)
                            sent += probe
                            if probeStatus == noErr || probe > 0 { break }
                            retries += 1
                        }
                        if sent >= data.count { return true }
                    }
                    continue
                }
                return false
            }
            return true
        }
    }

    public func close() {
        guard !closed else { return }
        closed = true
        SSLClose(context)
        // SSLDisposeContext is unavailable on macOS; the context is tiny and
        // released with the process. One per intercepted connection.
    }
}

#else

// MARK: - Non-Apple platforms

public enum SSLTunnelError: Error, LocalizedError {
    case create(String)
    case handshake(String)

    public var errorDescription: String? {
        switch self {
        case .create(let message): return "SSLContext 创建失败：\(message)"
        case .handshake(let message): return "TLS 握手失败：\(message)"
        }
    }
}

public final class SSLTunnel: @unchecked Sendable {
    public init(serverSide: Bool, fd: Int32, identity: AnyObject? = nil, peerHost: String? = nil) throws {
        throw SSLTunnelError.create("当前平台没有 SSLContext，TLS 终止不可用")
    }
    public func handshake() throws {}
    public func read(maxLength: Int = 65_536) -> Data? { nil }
    @discardableResult public func write(_ data: Data) -> Bool { false }
    public func close() {}
}

#endif
