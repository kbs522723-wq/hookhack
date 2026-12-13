import Foundation
import HookHackCore
import HookHackStore
import SQLite3
import Testing

private let monday = Date(timeIntervalSinceReferenceDate: 0)
private var utc: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    return calendar
}
private var reminderPlan: PlanContent {
    PlanContent(title: "読書", kind: .build, cue: Cue(kind: .time, time: "08:00"),
                firstAction: "本を開く", reminder: .every)
}

@Test func simultaneousDeferralsSurviveDeliveryAndArchiveRestore() async throws {
    let db = try HookStore(inMemory: utc)
    let p = try await db.createPlan(reminderPlan, at: monday)
    let day = try #require(LocalDay(monday, calendar: utc))
    async let a = db.respond(to: .later, planID: p.id, notificationDay: day, isDeferredNotification: false,
                             at: monday, operationID: "first")
    async let b = db.respond(to: .later, planID: p.id, notificationDay: day, isDeferredNotification: false,
                             at: monday, operationID: "second")
    let (first, second) = try await (a, b)
    #expect(first != second)
    let data = try await db.exportJSON()
    let restored = try HookStore(inMemory: utc)
    let counts = try await restored.replaceFromJSON(data)
    #expect(counts.deferrals == 1)
    let reservations = try await restored.pendingDeferrals(at: monday)
    #expect(reservations == [PlannedNotification(planID: p.id, day: day, date: monday.addingTimeInterval(1800), deferred: true)])
    let later = monday.addingTimeInterval(3600)
    let fired = try await restored.pendingDeferrals(at: later)
    #expect(fired.isEmpty)
    let again = try await restored.respond(to: .later, planID: p.id, notificationDay: day, isDeferredNotification: false,
                                         at: later, operationID: "after-delivery")
    #expect(!again)
    let tuesday = monday.addingTimeInterval(86400)
    let nextDay = try #require(LocalDay(tuesday, calendar: utc))
    let next = try await restored.respond(to: .later, planID: p.id, notificationDay: nextDay, isDeferredNotification: false,
                                         at: tuesday, operationID: "tomorrow")
    #expect(next)
}

@Test(arguments: [ReminderAction.started, .noneToday])
func notificationRecordsTodayOnceAndASeparateDeliveryCanRecordAfterDeletion(_ action: ReminderAction) async throws {
    let db = try HookStore(inMemory: utc)
    let p = try await db.createPlan(reminderPlan, at: monday)
    let yesterday = try #require(LocalDay(monday, calendar: utc))
    let today = monday.addingTimeInterval(86400)
    let original = action.operationID(identifier: "morning", delivered: monday)
    func respond(_ id: String) async throws -> Bool {
        try await db.respond(to: action, planID: p.id, notificationDay: yesterday, isDeferredNotification: false,
                             at: today, operationID: id)
    }
    let first = try await respond(original)
    let old = try await db.today(at: monday)
    let current = try await db.today(at: today)
    let record = try #require(current.opportunities.first)
    #expect(first && old.opportunities.isEmpty && current.opportunities.count == 1)
    #expect(record.outcome == (action == .started ? Outcome.started : Outcome.none))
    let ignored = try await respond("already-recorded")
    #expect(!ignored)
    try await db.deleteOpportunity(id: record.id, at: today)
    _ = try await respond(original)
    let afterReplay = try await db.today(at: today)
    #expect(afterReplay.opportunities.isEmpty)
    let new = try await respond(action.operationID(identifier: "morning", delivered: today))
    #expect(new)
}

@Test func editingCannotChangePlanKindOrAppendARevision() async throws {
    let db = try HookStore(inMemory: utc)
    let p = try await db.createPlan(reminderPlan, at: monday)
    var changed = p.content
    changed.kind = .replace
    let invalid = changed
    await #expect(throws: HookStoreError.self) {
        try await db.editPlan(id: p.id, content: invalid, at: monday.addingTimeInterval(60))
    }
    let persisted = try await db.plan(id: p.id)
    #expect(persisted == p)
}

@Test func versionOneStoreAndArchiveKeepExistingPlansWhenAddingDeferrals() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("test.sqlite")
    let first = try HookStore(fileURL: url, calendar: utc)
    let p = try await first.createPlan(reminderPlan, at: monday)
    let data = try await first.exportJSON()
    await first.close()

    // Recreate v1's schema and archive shape while preserving the real plan and revision.
    var handle: OpaquePointer?
    let opened = sqlite3_open(url.path, &handle)
    try #require(opened == SQLITE_OK)
    let downgrade = sqlite3_exec(handle, "DROP TABLE reminder_deferral; PRAGMA user_version = 1", nil, nil, nil)
    sqlite3_close(handle)
    try #require(downgrade == SQLITE_OK)

    let reopened = try HookStore(fileURL: url, calendar: utc)
    let migrated = try await reopened.plan(id: p.id)
    #expect(migrated == p)
    let day = try #require(LocalDay(monday, calendar: utc))
    let reserved = try await reopened.respond(to: .later, planID: p.id, notificationDay: day, isDeferredNotification: false,
                                             at: monday, operationID: "new")
    #expect(reserved)
    var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    json["version"] = 1
    json.removeValue(forKey: "deferrals")
    let legacy = try JSONSerialization.data(withJSONObject: json)
    let counts = try await reopened.replaceFromJSON(legacy)
    let restored = try await reopened.plan(id: p.id)
    #expect(counts.deferrals == 0 && restored == p)
    await reopened.close()
}

@Test func notificationAndAppStartShareOneRowAcrossDatabaseConnections() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("test.sqlite")
    let app = try HookStore(fileURL: url, calendar: utc)
    let notification = try HookStore(fileURL: url, calendar: utc)
    let plan = try await app.createPlan(reminderPlan, at: monday)
    let day = try #require(LocalDay(monday, calendar: utc))
    let signal = try await app.receiveSignal(planID: plan.id, source: .shortcut, at: monday, operationID: "signal")
    let signalID = try #require(signal.opportunityID)
    async let tap = notification.respond(to: .started, planID: plan.id, notificationDay: day,
                                         isDeferredNotification: false, at: monday, operationID: "notification")
    async let start = app.confirmStart(planID: plan.id, at: monday, amount: 3, operationID: "app")
    _ = try await (tap, start)
    let rows = try await app.opportunities(in: day...day)
    #expect(rows.map(\.id) == [signalID])
    #expect(rows.first?.prompted == true && rows.first?.amount == 3)
    await app.close()
    await notification.close()
}

@Test func staleManualConfirmationCannotDuplicateTodaysNotificationRecord() async throws {
    let db = try HookStore(inMemory: utc)
    let p = try await db.createPlan(reminderPlan, at: monday)
    let day = try #require(LocalDay(monday, calendar: utc))
    let manual = Opportunity(id: "manual", planID: p.id, revision: p.revision, localDay: day,
                             origin: .fallback, occurredAt: monday, outcome: .skipped)
    try await db.respond(to: .started, planID: p.id, notificationDay: day, isDeferredNotification: false,
                         at: monday, operationID: "notification")
    await #expect(throws: HookStoreError.self) { try await db.saveOpportunity(manual, replacing: nil, at: monday) }
    let rows = try await db.opportunities(in: day...day)
    #expect(rows.map(\.outcome) == [.started])
}
