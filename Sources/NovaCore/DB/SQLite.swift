import Foundation
// macOS/Linux use the system SQLite3 module; Windows links the vendored amalgamation.
#if canImport(SQLite3)
import SQLite3
#else
import CSQLite
#endif

/// A tiny, allocation-light SQLite wrapper.
/// One serialized connection, WAL journal, prepared statements, no ORM.
public enum SQLValue {
    case null
    case int(Int64)
    case double(Double)
    case text(String)
    case blob(Data)

    public static func opt(_ value: Int64?) -> SQLValue { value.map { .int($0) } ?? .null }
    public static func opt(_ value: String?) -> SQLValue { value.map { .text($0) } ?? .null }
    public static func opt(_ value: Date?) -> SQLValue { value.map { .int(Int64($0.timeIntervalSince1970 * 1000)) } ?? .null }
}

public struct Row {
    let stmt: OpaquePointer

    public func int(_ index: Int32) -> Int64 { sqlite3_column_int64(stmt, index) }
    public func int(_ index: Int32, default fallback: Int) -> Int {
        sqlite3_column_type(stmt, index) == SQLITE_NULL ? fallback : Int(sqlite3_column_int64(stmt, index))
    }
    public func double(_ index: Int32) -> Double { sqlite3_column_double(stmt, index) }
    public func string(_ index: Int32) -> String { string(index, default: "") }
    public func string(_ index: Int32, default fallback: String) -> String {
        guard let c = sqlite3_column_text(stmt, index) else { return fallback }
        return String(cString: c)
    }
    public func optString(_ index: Int32) -> String? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL, let c = sqlite3_column_text(stmt, index) else { return nil }
        return String(cString: c)
    }
    public func optInt(_ index: Int32) -> Int? {
        sqlite3_column_type(stmt, index) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(stmt, index))
    }
    public func data(_ index: Int32) -> Data {
        guard let blob = sqlite3_column_blob(stmt, index) else { return Data() }
        let count = Int(sqlite3_column_bytes(stmt, index))
        return Data(bytes: blob, count: count)
    }
    public func date(_ index: Int32) -> Date {
        Date(timeIntervalSince1970: Double(sqlite3_column_int64(stmt, index)) / 1000)
    }
    public func optDate(_ index: Int32) -> Date? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL else { return nil }
        return date(index)
    }
    /// JSON text column decoded into a dictionary.
    public func json(_ index: Int32) -> [String: String] {
        guard let text = optString(index), let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        var out: [String: String] = [:]
        for (k, v) in object { out[k] = "\(v)" }
        return out
    }
    public func jsonIntArray(_ index: Int32) -> [Int64] {
        guard let text = optString(index), let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return [] }
        return object.compactMap { ($0 as? NSNumber)?.int64Value }
    }
    public func jsonStringArray(_ index: Int32) -> [String] {
        guard let text = optString(index), let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return [] }
        return object.compactMap { $0 as? String }
    }
}

public enum DBError: Error, LocalizedError {
    case open(String)
    case prepare(String, sql: String)
    case step(String, sql: String)

    public var errorDescription: String? {
        switch self {
        case .open(let message): return "SQLite 打开失败: \(message)"
        case .prepare(let message, let sql): return "SQLite 语句编译失败: \(message) — \(sql.prefix(160))"
        case .step(let message, let sql): return "SQLite 执行失败: \(message) — \(sql.prefix(160))"
        }
    }
}

public final class Database: @unchecked Sendable {
    private var handle: OpaquePointer?
    private let lock = NSRecursiveLock()
    public let path: String

    public init(path: String) throws {
        self.path = path
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK, let db else {
            throw DBError.open(String(cString: sqlite3_errmsg(db)))
        }
        handle = db
        try exec("PRAGMA journal_mode=WAL;")
        try exec("PRAGMA synchronous=NORMAL;")
        try exec("PRAGMA foreign_keys=ON;")
        try exec("PRAGMA busy_timeout=5000;")
        try exec("PRAGMA cache_size=-65536;")
        try exec("PRAGMA temp_store=MEMORY;")
        try exec("PRAGMA mmap_size=134217728;")
        // A crash can leave a -wal file. PASSIVE checkpoints what it can without
        // blocking readers, including a CLI that shares this file with the app.
        try? exec("PRAGMA wal_checkpoint(PASSIVE);")
    }

    deinit {
        if let handle { sqlite3_close_v2(handle) }
    }

    public func exec(_ sql: String) throws {
        lock.lock(); defer { lock.unlock() }
        var err: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(handle, sql, nil, nil, &err) != SQLITE_OK {
            let message = err.map { String(cString: $0) } ?? "unknown"
            if let err { sqlite3_free(err) }
            throw DBError.step(message, sql: sql)
        }
    }

    public func execute(_ sql: String, _ binds: [SQLValue] = []) throws {
        _ = try rawRun(sql, binds)
    }

    /// INSERT/UPDATE/DELETE. Returns last insert rowid for INSERTs.
    @discardableResult
    public func run(_ sql: String, _ binds: [SQLValue] = []) throws -> Int64 {
        try rawRun(sql, binds)
    }

    private func rawRun(_ sql: String, _ binds: [SQLValue]) throws -> Int64 {
        lock.lock(); defer { lock.unlock() }
        let stmt = try prepare(sql, binds)
        defer { sqlite3_finalize(stmt) }
        let rc = sqlite3_step(stmt)
        guard rc == SQLITE_DONE || rc == SQLITE_ROW else {
            throw DBError.step(String(cString: sqlite3_errmsg(handle)), sql: sql)
        }
        return sqlite3_last_insert_rowid(handle)
    }

    public func query<T>(_ sql: String, _ binds: [SQLValue] = [], _ map: (Row) throws -> T) throws -> [T] {
        lock.lock(); defer { lock.unlock() }
        let stmt = try prepare(sql, binds)
        defer { sqlite3_finalize(stmt) }
        var out: [T] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW {
                out.append(try map(Row(stmt: stmt)))
            } else if rc == SQLITE_DONE {
                break
            } else {
                throw DBError.step(String(cString: sqlite3_errmsg(handle)), sql: sql)
            }
        }
        return out
    }

    public func queryOne<T>(_ sql: String, _ binds: [SQLValue] = [], _ map: (Row) throws -> T) throws -> T? {
        try query(sql, binds, map).first
    }

    public func scalarInt(_ sql: String, _ binds: [SQLValue] = []) throws -> Int {
        try queryOne(sql, binds) { Int($0.int(0)) } ?? 0
    }

    private var transactionDepth = 0

    public func transaction(_ body: () throws -> Void) throws {
        lock.lock(); defer { lock.unlock() }
        let nested = transactionDepth > 0
        let savepoint = "sp\(transactionDepth)"
        if nested { try exec("SAVEPOINT \(savepoint);") } else { try exec("BEGIN IMMEDIATE;") }
        transactionDepth += 1
        do {
            try body()
            transactionDepth -= 1
            if nested { try exec("RELEASE \(savepoint);") } else { try exec("COMMIT;") }
        } catch {
            transactionDepth -= 1
            if nested {
                try? exec("ROLLBACK TO \(savepoint);")
                try? exec("RELEASE \(savepoint);")
            } else {
                try? exec("ROLLBACK;")
            }
            throw error
        }
    }

    private func prepare(_ sql: String, _ binds: [SQLValue]) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw DBError.prepare(String(cString: sqlite3_errmsg(handle)), sql: sql)
        }
        for (offset, value) in binds.enumerated() {
            let index = Int32(offset + 1)
            let rc: Int32
            switch value {
            case .null:
                rc = sqlite3_bind_null(stmt, index)
            case .int(let v):
                rc = sqlite3_bind_int64(stmt, index, v)
            case .double(let v):
                rc = sqlite3_bind_double(stmt, index, v)
            case .text(let v):
                rc = sqlite3_bind_text(stmt, index, v, -1, SQLITE_TRANSIENT)
            case .blob(let v):
                rc = v.withUnsafeBytes { raw in
                    sqlite3_bind_blob(stmt, index, raw.baseAddress, Int32(v.count), SQLITE_TRANSIENT)
                }
            }
            guard rc == SQLITE_OK else {
                sqlite3_finalize(stmt)
                throw DBError.step("绑定参数 \(offset) 失败: \(String(cString: sqlite3_errmsg(handle)))", sql: sql)
            }
        }
        return stmt
    }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

// MARK: - JSON helpers

public enum JSONBox {
    public static func string(_ dict: [String: String]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys])) ?? Data("{}".utf8)
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    public static func string(_ array: [Int64]) -> String {
        (try? JSONEncoder().encode(array)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }

    public static func string(_ array: [String]) -> String {
        (try? JSONEncoder().encode(array)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }

    public static func string<V: Encodable>(_ value: V) -> String {
        (try? JSONEncoder().encode(value)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    public static func decode<T: Decodable>(_ type: T.Type, from text: String) -> T? {
        guard let data = text.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}
