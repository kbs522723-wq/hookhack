import Foundation
import HookHackCore
import HookHackStore
import SQLite3
import notify

private nonisolated enum CompletionRecordError: LocalizedError {
    case changed
    var errorDescription: String? { "記録が更新されています。開き直してください。" }
}

// 終了済みの実行は saveRitualRun の更新対象外。次の一手とシートの編集を一緒に確定する。
extension HookStore {
    func previousHandoff(for plan: String, before run: Date, file: URL) throws -> String? {
        try withHandoffStatement(file, write: false, sql: """
            SELECT handoff_note FROM ritual_run
            WHERE plan_id = ? AND ended_at <= ? AND state IN ('finished', 'abandoned')
            ORDER BY ended_at DESC, rowid DESC LIMIT 1
            """) { statement, _ in
            try bindHandoffText(plan, to: statement, at: 1)
            guard sqlite3_bind_double(statement, 2, run.timeIntervalSinceReferenceDate) == SQLITE_OK else {
                throw CocoaError(.fileReadCorruptFile)
            }
            switch sqlite3_step(statement) {
            case SQLITE_DONE: return nil
            case SQLITE_ROW:
                guard let bytes = sqlite3_column_text(statement, 0) else { return nil }
                return String(decoding: UnsafeBufferPointer(start: bytes, count: Int(sqlite3_column_bytes(statement, 0))),
                              as: UTF8.self)
            default: throw CocoaError(.fileReadUnknown)
            }
        }
    }

    func saveCompletionRecord(_ row: Opportunity, replacing previous: Opportunity, handoff: String,
                              runID: String, file: URL) throws {
        try withHandoffStatement(file, write: true, sql: """
            UPDATE ritual_run SET handoff_note = ?1 WHERE id = ?2 AND opportunity_id = ?3
            AND state = 'finished' AND (handoff_note IS NULL OR handoff_note = ?1)
            """) { statement, db in
            guard sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK else {
                throw CocoaError(.fileWriteUnknown)
            }
            defer {
                if sqlite3_get_autocommit(db) == 0 { sqlite3_exec(db, "ROLLBACK", nil, nil, nil) }
            }
            guard row.id == previous.id, try opportunity(id: row.id) == previous else {
                throw CompletionRecordError.changed
            }
            try bindHandoffText(handoff, to: statement, at: 1)
            try bindHandoffText(runID, to: statement, at: 2)
            try bindHandoffText(row.id, to: statement, at: 3)
            guard sqlite3_step(statement) == SQLITE_DONE, sqlite3_changes(db) == 1 else {
                throw CocoaError(.fileWriteUnknown)
            }
            try updateCompletionFields(row, in: db)
            guard sqlite3_exec(db, "COMMIT", nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
        }
        notify_post(HookStore.darwinNotificationName)
    }

    private func updateCompletionFields(_ row: Opportunity, in db: OpaquePointer) throws {
        let sql = """
            UPDATE opportunity SET outcome = ?, started_at = ?, amount = ?, unit = ?, used_mini = ?, used_fallback = ?,
                prompted = ?, automatic = ?, old_behavior = ?, substitute = ?, note = ?, updated_at = ? WHERE id = ?
            """
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw CocoaError(.coderReadCorrupt)
        }
        try bindHandoffText(row.outcome.rawValue, to: statement, at: 1)
        try bindHandoffText(row.unit, to: statement, at: 4)
        try bindHandoffText(row.automatic?.rawValue, to: statement, at: 8)
        try bindHandoffText(row.oldBehavior.rawValue, to: statement, at: 9)
        try bindHandoffText(row.substitute.rawValue, to: statement, at: 10)
        try bindHandoffText(row.note, to: statement, at: 11)
        try bindHandoffText(row.id, to: statement, at: 13)
        // 未回答の値は、用意した直後のバインド値（NULL）のままにする。
        if let started = row.startedAt, sqlite3_bind_double(statement, 2, started.timeIntervalSinceReferenceDate) != SQLITE_OK {
            throw CocoaError(.coderInvalidValue)
        }
        if let amount = row.amount, sqlite3_bind_double(statement, 3, amount) != SQLITE_OK { throw CocoaError(.coderInvalidValue) }
        guard sqlite3_bind_int(statement, 5, row.usedMini ? 1 : 0) == SQLITE_OK,
              sqlite3_bind_int(statement, 6, row.usedFallback ? 1 : 0) == SQLITE_OK,
              sqlite3_bind_int(statement, 7, row.prompted ? 1 : 0) == SQLITE_OK,
              sqlite3_bind_double(statement, 12, row.updatedAt.timeIntervalSinceReferenceDate) == SQLITE_OK,
              sqlite3_step(statement) == SQLITE_DONE, sqlite3_changes(db) == 1 else { throw CocoaError(.fileWriteUnknown) }
    }

    private func bindHandoffText(_ value: String?, to statement: OpaquePointer, at index: Int32) throws {
        guard let value else { return }
        let copied = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        let code = value.withCString {
            sqlite3_bind_text64(statement, index, $0, UInt64(value.utf8.count), copied, UInt8(SQLITE_UTF8))
        }
        guard code == SQLITE_OK else { throw CocoaError(.coderInvalidValue) }
    }

    private func withHandoffStatement<T>(_ file: URL, write: Bool, sql: String,
                                         body: (OpaquePointer, OpaquePointer) throws -> T) throws -> T {
        var connection: OpaquePointer?
        let status = sqlite3_open_v2(file.path, &connection, write ? SQLITE_OPEN_READWRITE : SQLITE_OPEN_READONLY, nil)
        defer { sqlite3_close_v2(connection) }
        guard status == SQLITE_OK, let db = connection else { throw CocoaError(.fileReadUnknown) }
        sqlite3_busy_timeout(db, 5_000)
        var query: OpaquePointer?
        defer { sqlite3_finalize(query) }
        guard sqlite3_prepare_v2(db, sql, -1, &query, nil) == SQLITE_OK, let query else {
            throw CocoaError(.coderReadCorrupt)
        }
        return try body(query, db)
    }
}
