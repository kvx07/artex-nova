import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public struct MCPToolSpec: Sendable, Hashable {
    public var name: String
    public var description: String
    public var schema: JSONValue
}

public struct MCPServerConfig: Sendable, Hashable, Identifiable {
    public var id: Int64
    public var name: String
    public var command: String
    public var args: [String]
    public var enabled: Bool
}

/// Minimal MCP client over stdio (JSON-RPC 2.0, newline-delimited).
/// One process per server; calls are serialized with a lock.
public final class MCPClient: @unchecked Sendable {
    public let name: String
    private let process = Process()
    private let stdinPipe = Pipe()
    private let stdoutPipe = Pipe()
    private let lock = NSLock()
    private var nextID = 1
    private var buffer = Data()
    private var running = false
    #if os(Windows)
    /// Pipe data arrives on a readability callback. `poll` and file descriptors are unavailable.
    private let stdoutReady = NSCondition()
    private var stdoutClosed = false
    #endif

    public init(name: String, command: String, args: [String]) {
        self.name = name
        #if os(Windows)
        // No /usr/bin/env. The operator supplies an executable path.
        process.executableURL = URL(fileURLWithPath: command)
        process.arguments = args
        #else
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [command] + args
        #endif
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = FileHandle.nullDevice
    }

    public func start() throws {
        #if os(Windows)
        observeStdout()
        #endif
        try process.run()
        // A bad command dies immediately; catch it here instead of waiting out the RPC timeout.
        Thread.sleep(forTimeInterval: 0.08)
        guard process.isRunning else {
            let code = process.terminationStatus
            throw MCPError.exited(code)
        }
        running = true
        _ = try request("initialize", params: [
            "protocolVersion": "2024-11-05",
            "capabilities": [:],
            "clientInfo": ["name": "nova", "version": "0.1.0"],
        ])
        try notify("notifications/initialized")
    }

    /// Simulates a server crash (SIGTERM without our stop bookkeeping).
    public func killForTesting() {
        process.terminate()
    }

    public func stop() {
        lock.lock(); defer { lock.unlock() }
        running = false
        process.terminate()
    }

    public func listTools() throws -> [MCPToolSpec] {
        let response = try request("tools/list", params: [:])
        guard let tools = response["tools"] as? [[String: Any]] else { return [] }
        return tools.compactMap { (item: [String: Any]) -> MCPToolSpec? in
            guard let name = item["name"] as? String else { return nil }
            let schema = item["inputSchema"].map { Self.json($0) } ?? .object([:])
            return MCPToolSpec(name: name, description: item["description"] as? String ?? "", schema: schema)
        }
    }

    public func call(tool: String, arguments: JSONValue) throws -> String {
        let response = try request("tools/call", params: [
            "name": tool,
            "arguments": Self.any(arguments),
        ])
        if let content = response["content"] as? [[String: Any]] {
            let texts = content.compactMap { $0["text"] as? String }
            if !texts.isEmpty { return texts.joined(separator: "\n") }
        }
        return String(data: (try? JSONSerialization.data(withJSONObject: response)) ?? Data(), encoding: .utf8) ?? ""
    }

    // MARK: - JSON bridging

    public static func json(_ any: Any) -> JSONValue {
        switch any {
        case let value as String: return .string(value)
        case let value as Bool: return .bool(value)
        case let value as Int: return .number(Double(value))
        case let value as Double: return .number(value)
        case let value as [Any]: return .array(value.map(json))
        case let value as [String: Any]: return .object(value.mapValues(json))
        default: return .null
        }
    }

    static func any(_ value: JSONValue) -> Any {
        switch value {
        case .null: return NSNull()
        case .bool(let v): return v
        case .number(let v): return v
        case .string(let v): return v
        case .array(let items): return items.map(any)
        case .object(let map): return map.mapValues(any)
        }
    }

    // MARK: - JSON-RPC

    private func notify(_ method: String) throws {
        let payload: [String: Any] = ["jsonrpc": "2.0", "method": method]
        try writeLine(payload)
    }

    private func request(_ method: String, params: [String: Any]) throws -> [String: Any] {
        lock.lock(); defer { lock.unlock() }
        guard running else { throw MCPError.notRunning }
        let id = nextID
        nextID += 1
        try writeLine(["jsonrpc": "2.0", "id": id, "method": method, "params": params])
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            let remaining = max(0.1, deadline.timeIntervalSinceNow)
            guard let line = try readLine(timeout: remaining),
                  let object = try JSONSerialization.jsonObject(with: line) as? [String: Any] else {
                // A dead child is not a timeout: report why the server is gone.
                if !process.isRunning {
                    throw MCPError.exited(process.terminationStatus)
                }
                throw MCPError.timeout(method)
            }
            // Servers may interleave notifications or unrelated replies; only our id counts.
            guard let responseID = object["id"] as? Int, responseID == id else { continue }
            if let error = object["error"] as? [String: Any] {
                throw MCPError.remote(error["message"] as? String ?? "\(error)")
            }
            return object["result"] as? [String: Any] ?? [:]
        }
        throw MCPError.timeout(method)
    }

    private func writeLine(_ object: [String: Any]) throws {
        var data = try JSONSerialization.data(withJSONObject: object)
        data.append(0x0A)
        #if os(Windows)
        do {
            try stdinPipe.fileHandleForWriting.write(contentsOf: data)
        } catch {
            if !process.isRunning { throw MCPError.exited(process.terminationStatus) }
            throw MCPError.notRunning
        }
        #else
        let fd = stdinPipe.fileHandleForWriting.fileDescriptor
        // A dead child turns the write into SIGPIPE, which kills the whole app.
        // Disable it on this descriptor and treat EPIPE as a normal error.
        #if canImport(Darwin)
        _ = fcntl(fd, F_SETNOSIGPIPE, 1)
        #elseif canImport(Glibc)
        _ = signal(SIGPIPE, SIG_IGN)
        #endif
        let written = data.withUnsafeBytes { buffer -> Int in
            guard let base = buffer.baseAddress else { return -1 }
            return write(fd, base, data.count)
        }
        guard written == data.count else {
            if !process.isRunning { throw MCPError.exited(process.terminationStatus) }
            throw MCPError.notRunning
        }
        #endif
    }

    #if os(Windows)
    private func observeStdout() {
        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            guard let self else { return }
            let chunk = handle.availableData
            self.stdoutReady.lock()
            if chunk.isEmpty {
                self.stdoutClosed = true
            } else {
                self.buffer.append(chunk)
            }
            self.stdoutReady.signal()
            self.stdoutReady.unlock()
        }
    }

    private func readLine(timeout: TimeInterval) throws -> Data? {
        let deadline = Date().addingTimeInterval(timeout)
        stdoutReady.lock()
        defer { stdoutReady.unlock() }
        while true {
            if let newline = buffer.firstIndex(of: 0x0A) {
                let line = Data(buffer[buffer.startIndex..<newline])
                buffer.removeSubrange(buffer.startIndex...newline)
                return line
            }
            if stdoutClosed { return nil }
            if deadline.timeIntervalSinceNow <= 0 { return nil }
            stdoutReady.wait(until: deadline)
        }
    }
    #else
    private func readLine(timeout: TimeInterval) throws -> Data? {
        let deadline = Date().addingTimeInterval(timeout)
        let fd = stdoutPipe.fileHandleForReading.fileDescriptor
        while Date() < deadline {
            if let newline = buffer.firstIndex(of: 0x0A) {
                let line = buffer[buffer.startIndex..<newline]
                buffer.removeSubrange(buffer.startIndex...newline)
                return line
            }
            // poll before touching availableData: the latter blocks forever when the
            // server is alive but silent, and we are holding the lock.
            var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&descriptor, 1, 100)
            if ready < 0 { return nil }
            guard ready > 0 else { continue }
            let chunk = stdoutPipe.fileHandleForReading.availableData
            if chunk.isEmpty { return nil }
            buffer.append(chunk)
        }
        return nil
    }
    #endif

}

public enum MCPError: Error, LocalizedError {
    case notRunning
    case exited(Int32)
    case timeout(String)
    case remote(String)

    public var errorDescription: String? {
        switch self {
        case .notRunning: return "MCP 服务未启动"
        case .exited(let code): return "MCP 服务进程已退出（code \(code)）；检查 command 是否存在"
        case .timeout(let method): return "MCP 调用超时：\(method)"
        case .remote(let message): return "MCP 返回错误：\(message)"
        }
    }
}
