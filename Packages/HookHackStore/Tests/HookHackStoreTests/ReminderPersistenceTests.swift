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

@Test func planAlarmNormalizesWritesAndFiltersPendingDeferralsWithoutDeletingThem() async throws {
    let db = try HookStore(inMemory: utc)
    var content = reminderPlan
    content.useAlarm = true
    content.reminder = .thinned
    let created = try await db.createPlan(content, at: monday)
    #expect(created.content.useAlarm == nil)
    let day = try #require(LocalDay(monday, calendar: utc))
    let accepted = try await db.respond(to: .later, planID: created.id, notificationDay: day,
                                        isDeferredNotification: false, at: monday, operationID: "later")
    #expect(accepted)
    content.reminder = .every
    let saved = try await db.editPlan(id: created.id, content: content, at: monday + 1)
    let alarm = try #require(PlanAlarm(saved))
    let revision = try await db.planRevision(planID: saved.id, revision: saved.revision)
    #expect(revision?.version.content.useAlarm == true)
    let remaining: PlanAlarm.Remaining = [saved.id: [alarm.id]]
    let hidden = try await db.pendingDeferrals(at: monday + 2, remaining: remaining)
    #expect(hidden.isEmpty)

    let data = try await db.exportJSON()
    let reopened = try HookStore(inMemory: utc)
    let counts = try await reopened.replaceFromJSON(data)
    let restored = try await reopened.plan(id: saved.id)
    #expect(restored == saved && counts.deferrals == 1)
    content.reminder = .thinned
    let edited = try await reopened.editPlan(id: saved.id, content: content, at: monday + 3)
    #expect(edited.content.useAlarm == nil)
    let stillHidden = try await reopened.pendingDeferrals(at: monday + 4, remaining: remaining)
    let visible = try await reopened.pendingDeferrals(at: monday + 4)
    #expect(stillHidden.isEmpty && visible.map(\.planID) == [saved.id])
}

@Test func reminderTrialSurvivesRevisionAndArchiveWithoutReschedulingLater() async throws {
    let db = try HookStore(inMemory: utc)
    let plan = try await db.createPlan(reminderPlan, at: monday)
    let day = try #require(LocalDay(monday, calendar: utc))
    let accepted = try await db.respond(to: .later, planID: plan.id, notificationDay: day,
                                        isDeferredNotification: false, at: monday, operationID: "later")
    let pending = try await db.pendingDeferrals(at: monday)
    #expect(accepted && pending.count == 1)

    let content = try #require(plan.content.applyingReminderTrial(.start, on: day))
    let now = monday.addingTimeInterval(60)
    let saved = try await db.editPlan(id: plan.id, content: content, expectedRevision: plan.revision, at: now)
    let current = try await db.plan(id: plan.id)
    let original = try await db.planRevision(planID: plan.id, revision: plan.revision)
    #expect(saved.revision == plan.revision + 1)
    #expect(current == saved && saved.content == content)
    #expect(original?.version.content == plan.content)
    let afterStart = try await db.pendingDeferrals(at: now)
    #expect(afterStart.isEmpty)

    let data = try await db.exportJSON()
    var west = utc
    west.timeZone = try #require(TimeZone(secondsFromGMT: -8 * 3600))
    let restored = try HookStore(inMemory: west)
    let counts = try await restored.replaceFromJSON(data)
    let copy = try await restored.plan(id: plan.id)
    let revision = try await restored.planRevision(planID: plan.id, revision: saved.revision)
    let afterImport = try await restored.pendingDeferrals(at: now)
    #expect(counts.revisions == 2 && counts.deferrals == 1)
    #expect(copy == saved)
    #expect(revision?.version.content == content)
    #expect(afterImport.isEmpty)
}

@Test func reminderTrialCountsOnlyTheTwoSevenDayRangesForItsPlan() async throws {
    let db = try HookStore(inMemory: utc)
    let original = try await db.createPlan(reminderPlan, at: monday)
    let other = try await db.createPlan(reminderPlan, at: monday)
    let date = monday.addingTimeInterval(10 * 86400)
    let day = try #require(LocalDay(date, calendar: utc))
    let content = try #require(original.content.applyingReminderTrial(.start, on: day))
    let trial = try #require(content.reminderTrial)
    let plan = try await db.editPlan(id: original.id, content: content, at: date)
    let rows: [(Int, Outcome)] = [
        (-8, .started), (-7, .started), (-6, .unknown), (-4, .none), (-1, .skipped),
        (0, .started),
        (1, .started), (2, .none), (3, .skipped), (4, .unknown), (7, .started), (8, .started)
    ]
    for (offset, outcome) in rows {
        let localDay = try #require(day.adding(days: offset))
        let occurred = date.addingTimeInterval(Double(offset) * 86400)
        let row = Opportunity(id: "row-\(offset)", planID: plan.id,
                              revision: offset < 0 ? original.revision : plan.revision,
                              localDay: localDay, origin: .manual, occurredAt: occurred, outcome: outcome)
        try await db.saveOpportunity(row, replacing: nil, at: occurred)
    }
    let unrelated = Opportunity(id: "other", planID: other.id, revision: other.revision, localDay: trial.firstDay,
                                origin: .manual, occurredAt: date.addingTimeInterval(86400), outcome: .started)
    try await db.saveOpportunity(unrelated, replacing: nil, at: unrelated.occurredAt)
    let running = try await db.reminderTrialResult(for: plan, on: trial.lastDay)
    #expect(running == nil)
    let later = try #require(day.adding(days: 60))
    let result = try await db.reminderTrialResult(for: plan, on: later)
    #expect(result?.before.opportunities == 2)
    #expect(result?.before.started == 1)
    #expect(result?.during.opportunities == 3)
    #expect(result?.during.started == 2)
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
