// Type-only stub of the WinSDK surface NovaCore uses.
// Built as a module named `WinSDK` so `-D NOVA_WIN_SIM` can type-check the
// Windows branches on macOS. Not linked, not shipped.
import Foundation

public typealias SOCKET = UInt64
public let INVALID_SOCKET: SOCKET = ~0
public typealias WORD = UInt16
public typealias USHORT = UInt16
public typealias ULONG = UInt32
public typealias ADDRESS_FAMILY = UInt16

public struct WSADATA { public init() {} }
public func WSAStartup(_ version: WORD, _ data: UnsafeMutablePointer<WSADATA>) -> Int32 { 0 }

public let AF_INET: Int32 = 2
public let SOCK_STREAM: Int32 = 1
public let IPPROTO_TCP: Int32 = 6

public struct in_addr {
    public struct S_un_ { public var S_addr: ULONG }
    public var S_un: S_un_
    public init() { S_un = S_un_(S_addr: 0) }
}

public struct sockaddr_in {
    public var sin_family: ADDRESS_FAMILY
    public var sin_port: USHORT
    public var sin_addr: in_addr
    public init() { sin_family = 0; sin_port = 0; sin_addr = in_addr() }
}

public struct sockaddr { public init() {} }

public struct addrinfo {
    public var ai_family: Int32
    public var ai_socktype: Int32
    public var ai_protocol: Int32
    public var ai_addr: UnsafeMutablePointer<sockaddr>?
    public var ai_addrlen: Int32
    public var ai_next: UnsafeMutablePointer<addrinfo>?
    public init() {
        ai_family = 0; ai_socktype = 0; ai_protocol = 0
        ai_addr = nil; ai_addrlen = 0; ai_next = nil
    }
}

public func socket(_ af: Int32, _ type: Int32, _ proto: Int32) -> SOCKET { INVALID_SOCKET }
public func bind(_ s: SOCKET, _ name: UnsafePointer<sockaddr>, _ len: Int32) -> Int32 { 0 }
public func listen(_ s: SOCKET, _ backlog: Int32) -> Int32 { 0 }
public func accept(_ s: SOCKET, _ addr: UnsafeMutablePointer<sockaddr>?, _ len: UnsafeMutablePointer<Int32>?) -> SOCKET { INVALID_SOCKET }
public func closesocket(_ s: SOCKET) -> Int32 { 0 }
public func recv(_ s: SOCKET, _ buf: UnsafeMutableRawPointer?, _ len: Int32, _ flags: Int32) -> Int32 { 0 }
public func send(_ s: SOCKET, _ buf: UnsafeRawPointer?, _ len: Int32, _ flags: Int32) -> Int32 { 0 }
public func connect(_ s: SOCKET, _ name: UnsafePointer<sockaddr>, _ len: Int32) -> Int32 { 0 }
public func inet_addr(_ cp: UnsafePointer<CChar>) -> ULONG { 0 }
public func getaddrinfo(
    _ node: UnsafePointer<CChar>?, _ service: UnsafePointer<CChar>?,
    _ hints: UnsafePointer<addrinfo>?, _ result: UnsafeMutablePointer<UnsafeMutablePointer<addrinfo>?>?
) -> Int32 { 0 }
public func freeaddrinfo(_ info: UnsafeMutablePointer<addrinfo>?) {}
