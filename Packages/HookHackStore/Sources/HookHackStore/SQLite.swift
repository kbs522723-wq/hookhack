import Foundation
import SQLite3
import HookHackCore

public struct HookStoreError: LocalizedError, Sendable {
    public let message: String
    public var errorDescription: String? { message }

    init(_ message: String) { self.message = message }
}

enum SQLValue {
    case null, int(Int), real(Double), text(String)

    static func bool(_ value: Bool) -> Self { .int(value ? 1 : 0) }
    static func string(_ value: String?) -> Self { value.map(Self.text) ?? .null }
    static func number(_ value: Double?) -> Self { value.map(Self.real) ?? .null }
    static func date(_ value: Date?) -> Self { number(value?.timeIntervalSinceReferenceDate) }

    static func json<T: Encodable>(_ value: T) throws -> Self {
        .text(String(decoding: try JSONEncoder().encode(value), as: UTF8.self))
    }
}

typealias Fields = [(String, SQLValue)]

struct SQLRow {
    let values: [String: SQLValue]

    func string(_ key: String) throws -> String {
        guard case let .text(value) = values[key] else { throw HookStoreError("文字列を読めません (\(key))") }
        return value
    }

    func int(_ key: String) throws -> Int {
        guard case let .int(value) = values[key] else { throw HookStoreError("整数を読めません (\(key))") }
        return value
    }

    func double(_ key: String) throws -> Double {
        switch values[key] {
        case let .real(value): return value
        case let .int(value): return Double(value)
        default: throw HookStoreError("数値を読めません (\(key))")
        }
    }

    func bool(_ key: String) throws -> Bool { try int(key) == 1 }
    func date(_ key: String) throws -> Date { Date(timeIntervalSinceReferenceDate: try double(key)) }

    func day(_ key: String) throws -> LocalDay {
        guard let day = try LocalDay(string(key)) else { throw HookStoreError("日付が不正です (\(key))") }
        return day
    }

    func enumeration<T: RawRepresentable>(_ key: String) throws -> T where T.RawValue == String {
        guard let value = try T(rawValue: string(key)) else { throw HookStoreError("列の値が不正です (\(key))") }
        return value
    }

    func json<T: Decodable>(_ key: String, as type: T.Type = T.self) throws -> T {
        try JSONDecoder().decode(type, from: Data(string(key).utf8))
    }

    func optional<T>(_ key: String, _ read: (String) throws -> T) throws -> T? {
        if case .null = values[key] { return nil }
        return try read(key)
    }
}

protocol SQLRecord {
    static var table: String { get }
    init(row: SQLRow) throws
    var fields: Fields { get throws }
}

final class SQLiteConnection {
    private var handle: OpaquePointer?

    init(path: String) throws {
        var opened: OpaquePointer?
        let code = sqlite3_open_v2(path, &opened, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        guard code == SQLITE_OK, let opened else {
            let message = opened.map { String(cString: sqlite3_errmsg($0)) } ?? String(cString: sqlite3_errstr(code))
            sqlite3_close_v2(opened)
            throw HookStoreError("SQLite \(code): \(message)")
        }
        handle = opened
        do {
            try check(sqlite3_busy_timeout(opened, 5_000))
            try execute("PRAGMA foreign_keys = ON")
            let mode = try rows("PRAGMA journal_mode = WAL").first?.string("journal_mode")
            guard mode == (path == ":memory:" ? "memory" : "wal") else {
                throw HookStoreError("SQLite: WAL を設定できません (\(mode ?? ""))")
            }
            try migrate()
        } catch {
            close()
            throw error
        }
    }

    deinit { close() }

    func close() {
        if let handle { sqlite3_close_v2(handle) }
        handle = nil
    }

    private func check(_ code: Int32) throws {
        guard code != SQLITE_OK else { return }
        let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? String(cString: sqlite3_errstr(code))
        throw HookStoreError("SQLite \(code): \(message)")
    }

    private func withStatement<T>(_ sql: String, _ arguments: [SQLValue],
                                  _ body: (OpaquePointer) throws -> T) throws -> T {
        guard let handle else { throw HookStoreError("SQLite: 接続は閉じています") }
        var prepared: OpaquePointer?
        let code = sqlite3_prepare_v2(handle, sql, -1, &prepared, nil)
        defer { sqlite3_finalize(prepared) }
        try check(code)
        guard let stmt = prepared, Int(sqlite3_bind_parameter_count(stmt)) == arguments.count else {
            throw HookStoreError("SQLite: SQL と引数の数が一致しません")
        }
        for (offset, value) in arguments.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case .null: try check(sqlite3_bind_null(stmt, index))
            case let .int(value): try check(sqlite3_bind_int64(stmt, index, Int64(value)))
            case let .real(value):
                guard value.isFinite else { throw HookStoreError("SQLite: 有限の数値が必要です") }
                try check(sqlite3_bind_double(stmt, index, value))
            case let .text(value):
                // 一時バッファはここで解放される。NUL を含むメモも長さを渡して保存する。
                let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                let size = UInt64(value.utf8.count)
                try value.withCString { bytes in
                    try check(sqlite3_bind_text64(stmt, index, bytes, size, transient, UInt8(SQLITE_UTF8)))
                }
            }
        }
        return try body(stmt)
    }

    @discardableResult
    func execute(_ sql: String, _ arguments: [SQLValue] = []) throws -> Int {
        try withStatement(sql, arguments) { stmt in
            let code = sqlite3_step(stmt)
            guard code == SQLITE_DONE else {
                try check(code)
                throw HookStoreError("SQLite: 更新が完了しませんでした")
            }
            return Int(sqlite3_changes(sqlite3_db_handle(stmt)))
        }
    }

    func rows(_ sql: String, _ arguments: [SQLValue] = []) throws -> [SQLRow] {
        try withStatement(sql, arguments) { stmt in
            var rows: [SQLRow] = []
            while true {
                let code = sqlite3_step(stmt)
                if code == SQLITE_DONE { return rows }
                guard code == SQLITE_ROW else {
                    try check(code)
                    throw HookStoreError("SQLite: 行を読み出せません")
                }
                var values: [String: SQLValue] = [:]
                for index in 0..<sqlite3_column_count(stmt) {
                    let key = String(cString: sqlite3_column_name(stmt, index))
                    switch sqlite3_column_type(stmt, index) {
                    case SQLITE_INTEGER: values[key] = .int(Int(sqlite3_column_int64(stmt, index)))
                    case SQLITE_FLOAT: values[key] = .real(sqlite3_column_double(stmt, index))
                    case SQLITE_TEXT:
                        guard let bytes = sqlite3_column_text(stmt, index) else { throw HookStoreError("SQLite: \(key) を読めません") }
                        let count = Int(sqlite3_column_bytes(stmt, index))
                        values[key] = .text(String(decoding: UnsafeBufferPointer(start: bytes, count: count), as: UTF8.self))
                    case SQLITE_NULL: values[key] = .null
                    default: throw HookStoreError("SQLite: 未対応の列です (\(key))")
                    }
                }
                rows.append(SQLRow(values: values))
            }
        }
    }

    func transaction<T>(write: Bool, _ body: () throws -> T) throws -> T {
        try execute(write ? "BEGIN IMMEDIATE" : "BEGIN")
        do {
            let value = try body()
            try execute("COMMIT")
            return value
        } catch {
            if let handle, sqlite3_get_autocommit(handle) == 0 { try execute("ROLLBACK") }
            throw error
        }
    }

    func records<T: SQLRecord>(_ type: T.Type, _ clause: String = "", _ arguments: [SQLValue] = []) throws -> [T] {
        try rows("SELECT * FROM \(T.table) \(clause)", arguments).map(T.init(row:))
    }

    func insert<T: SQLRecord>(_ record: T) throws {
        let fields = try record.fields
        let columns = fields.map { $0.0 }.joined(separator: ", ")
        let placeholders = fields.map { _ in "?" }.joined(separator: ", ")
        try execute("INSERT INTO \(T.table) (\(columns)) VALUES (\(placeholders))", fields.map { $0.1 })
    }

    func update<T: SQLRecord>(_ record: T, id: String) throws {
        let fields = try record.fields.filter { $0.0 != "id" }
        let setters = fields.map { "\($0.0) = ?" }.joined(separator: ", ")
        let count = try execute("UPDATE \(T.table) SET \(setters) WHERE id = ?", fields.map { $0.1 } + [.text(id)])
        guard count == 1 else { throw HookStoreError("\(T.table) に対象が見つかりません") }
    }
}
