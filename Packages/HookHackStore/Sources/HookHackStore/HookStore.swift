import CoreFoundation
import Foundation
import HookHackCore
import Synchronization

public actor HookStore {
    public static let darwinNotificationName = "com.hookhack.store.changed"
    private static let subscribers = Mutex<[String: [UUID: AsyncStream<Void>.Continuation]]>([:])

    let db: SQLiteConnection
    let calendar: Calendar
    private let channel: String
    private let fileBacked: Bool

    public init(fileURL: URL, calendar: Calendar = .autoupdatingCurrent) throws {
        guard fileURL.isFileURL else { throw HookStoreError("SQLite: ファイルの URL が必要です") }
        let path = fileURL.standardizedFileURL.resolvingSymlinksInPath().path
        db = try SQLiteConnection(path: path)
        channel = path
        fileBacked = true
        self.calendar = calendar
    }

    public init(inMemory calendar: Calendar = .autoupdatingCurrent) throws {
        db = try SQLiteConnection(path: ":memory:")
        channel = UUID().uuidString
        fileBacked = false
        self.calendar = calendar
    }

    public func close() { db.close() }

    public func changes() -> AsyncStream<Void> {
        let key = channel
        let id = UUID()
        let pair = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        pair.continuation.onTermination = { _ in
            Self.subscribers.withLock { channels in
                channels[key]?.removeValue(forKey: id)
                if channels[key]?.isEmpty == true { channels.removeValue(forKey: key) }
            }
        }
        Self.subscribers.withLock { $0[key, default: [:]][id] = pair.continuation }
        return pair.stream
    }

    func notifyChange() {
        let listeners = Self.subscribers.withLock { $0[channel].map { Array($0.values) } ?? [] }
        for listener in listeners { listener.yield(()) }
        if fileBacked {
            CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                                 CFNotificationName(rawValue: Self.darwinNotificationName as CFString),
                                                 nil, nil, true)
        }
    }

    func command<T: Codable>(_ kind: String, operationID: String?, at date: Date,
                             _ perform: () throws -> T) throws -> T {
        try command(kind, operationID: operationID, at: date, prepare: { () }) { _ in try perform() }
    }

    func activePlanCommand<T: Codable>(_ kind: String, planID: String, operationID: String, at date: Date,
                                       _ perform: (Plan) throws -> T) throws -> T {
        try command(kind, operationID: operationID, at: date, prepare: { try activePlan(planID) }, perform)
    }

    private func command<T: Codable, Context>(_ kind: String, operationID: String?, at date: Date,
                                              prepare: () throws -> Context, _ perform: (Context) throws -> T) throws -> T {
        var replay = false
        let result: T = try db.transaction(write: true) {
            let context = try prepare()
            if let operationID, let receipt = try db.records(CommandReceipt.self, "WHERE operation_id = ?",
                                                             [.text(operationID)]).first {
                guard receipt.kind == kind else { throw HookStoreError("別の操作が同じ operation_id を使っています") }
                replay = true
                return try JSONDecoder().decode(T.self, from: Data(receipt.result.utf8))
            }
            let value = try perform(context)
            if let operationID {
                let encoded = try JSONEncoder().encode(value)
                try db.insert(CommandReceipt(operationID: operationID, kind: kind,
                                             result: String(decoding: encoded, as: UTF8.self), createdAt: date))
            }
            return value
        }
        if !replay { notifyChange() }
        return result
    }

    func localDay(at date: Date) throws -> LocalDay {
        guard let day = LocalDay(date, calendar: calendar) else { throw HookStoreError("時刻を暦日に変換できません") }
        return day
    }

    func required<T: SQLRecord>(_ type: T.Type, id: String) throws -> T {
        guard let row = try db.records(type, "WHERE id = ?", [.text(id)]).first else {
            throw HookStoreError("\(T.table) に対象が見つかりません")
        }
        return row
    }
}
