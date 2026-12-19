import Foundation
import HookHackCore
import HookHackStore
import Testing

private struct StoreFixture {
    let store: HookStore
    let midnight: Date

    init() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        midnight = try #require(calendar.date(from: DateComponents(year: 2026, month: 5, day: 1)))
        store = try HookStore(inMemory: calendar)
    }

    func makePlan(_ cue: CueKind = .time, kind: PlanKind = .build) async throws -> Plan {
        let content = PlanContent(title: "読書", kind: kind,
                                  cue: Cue(kind: cue, text: "読書の時間", time: cue == .time ? "20:00" : nil),
                                  firstAction: "本を開く", unit: "ページ",
                                  steps: kind == .ritual ? [RitualStep(id: "open", title: "本を開く")] : [])
        return try await store.createPlan(content, at: midnight)
    }

    func readPendingSignal(for plan: Plan) async throws -> Opportunity {
        let signal = try await store.receiveSignal(planID: plan.id, source: .shortcut, at: midnight,
                                                   operationID: "signal")
        let day = try await store.today(at: midnight)
        let id = try #require(signal.opportunityID)
        return try #require(day.opportunities.first { $0.id == id && $0.outcome == .unknown })
    }
}

@Test func previousRecordsSkipUnknownAndExcludeTodayForEachPlan() async throws {
    let f = try StoreFixture()
    let plan = try await f.makePlan()
    let onlyToday = try await f.makePlan(.event)
    let first = try await f.store.today(at: f.midnight)
    let skipped = Opportunity(id: "skipped", planID: plan.id, revision: plan.revision, localDay: first.day,
                              origin: .scheduled, occurredAt: f.midnight, outcome: .skipped)
    try await f.store.saveOpportunity(skipped, replacing: nil, at: f.midnight)
    try await f.store.receiveSignal(planID: plan.id, source: .shortcut, at: f.midnight.addingTimeInterval(86400),
                                    operationID: "pending")

    let now = f.midnight.addingTimeInterval(2 * 86400)
    try await f.store.recordStarted(planID: plan.id, at: now, operationID: "today")
    try await f.store.recordStarted(planID: onlyToday.id, at: now, operationID: "only-today")
    let today = try await f.store.today(at: now)
    let previous = try await f.store.previousRecords(planIDs: [plan.id, onlyToday.id], before: today.day)
    #expect(previous == [plan.id: skipped])
}

@Test(arguments: [0, 60])
func previousRecordsOrderByOccurrenceThenIDDespiteLaterEdits(_ seconds: Int) async throws {
    let f = try StoreFixture()
    let plan = try await f.makePlan(.event)
    let first = try await f.store.today(at: f.midnight)
    let a = Opportunity(id: "a", planID: plan.id, revision: plan.revision, localDay: first.day,
                        origin: .manual, occurredAt: f.midnight.addingTimeInterval(Double(seconds)), outcome: .none)
    let b = Opportunity(id: "b", planID: plan.id, revision: plan.revision, localDay: first.day,
                        origin: .manual, occurredAt: f.midnight, outcome: .skipped)
    try await f.store.saveOpportunity(a, replacing: nil, at: a.occurredAt)
    try await f.store.saveOpportunity(b, replacing: nil, at: a.occurredAt.addingTimeInterval(60))

    let tomorrow = try await f.store.today(at: f.midnight.addingTimeInterval(86400))
    let previous = try await f.store.previousRecords(planIDs: [plan.id], before: tomorrow.day)
    #expect(previous[plan.id]?.id == (seconds == 0 ? b.id : a.id))
}

@Test(arguments: [CueKind.routine, .time])
func scheduledStartUpdatesTheConfirmedSignalForThatDay(_ cue: CueKind) async throws {
    let f = try StoreFixture()
    let plan = try await f.makePlan(cue)
    let pending = try await f.readPendingSignal(for: plan)
    let firstStart = f.midnight.addingTimeInterval(60)
    var confirmed = pending
    confirmed.outcome = .started
    confirmed.startedAt = firstStart
    confirmed.prompted = true
    confirmed.amount = 1
    try await f.store.saveOpportunity(confirmed, replacing: pending, at: firstStart, operationID: "first-start")

    let later = f.midnight.addingTimeInterval(3600)
    let updated = try await f.store.recordStarted(planID: plan.id, at: later, amount: 3, operationID: "second-start")
    let day = try await f.store.today(at: later)
    #expect(updated.id == pending.id)
    #expect(day.opportunities == [updated])
    #expect(updated.amount == 3)
}

@Test(arguments: [CueKind.event, .urge], [1, 10])
func unscheduledStartsWithinTenSecondsShareOneRecord(_ cue: CueKind, _ seconds: Int) async throws {
    let f = try StoreFixture()
    let plan = try await f.makePlan(cue)
    let first = try await f.store.recordStarted(planID: plan.id, at: f.midnight, operationID: "first")
    let again = f.midnight.addingTimeInterval(Double(seconds))
    let second = try await f.store.recordStarted(planID: plan.id, at: again, operationID: "second")
    #expect(second.id == first.id)

    let outside = again.addingTimeInterval(11)
    let third = try await f.store.recordStarted(planID: plan.id, at: outside, operationID: "third")
    let day = try await f.store.today(at: outside)
    #expect(third.id != first.id)
    #expect(day.opportunities.map(\.id) == [first.id, third.id])
}

@Test(arguments: [Outcome.started, Outcome.none])
func notificationReadBeforeAppStartLeavesOneConfirmedRecord(_ notificationOutcome: Outcome) async throws {
    let f = try StoreFixture()
    let plan = try await f.makePlan()
    let notificationSnapshot = try await f.readPendingSignal(for: plan)
    let appStart = f.midnight.addingTimeInterval(1)
    try await f.store.recordStarted(planID: plan.id, at: appStart, operationID: "app")

    let response = appStart.addingTimeInterval(1)
    var row = notificationSnapshot
    row.outcome = notificationOutcome
    row.startedAt = notificationOutcome == .started ? response : nil
    row.prompted = true
    do {
        try await f.store.saveOpportunity(row, replacing: notificationSnapshot, at: response, operationID: "notification")
    } catch is HookStoreError {
        // The app may already have changed the row the notification read.
    }
    let day = try await f.store.today(at: response)
    let confirmed = day.opportunities.filter { $0.outcome != .unknown }
    #expect(confirmed.count == 1)
}

@Test(arguments: [PlanStatus.paused, .archived])
func inactivePlansRejectNewSignals(_ status: PlanStatus) async throws {
    let f = try StoreFixture()
    let plan = try await f.makePlan()
    try await f.store.setPlanStatus(id: plan.id, status: status, at: f.midnight)
    await #expect(throws: HookStoreError.self) {
        try await f.store.receiveSignal(planID: plan.id, source: .shortcut, at: f.midnight, operationID: "signal")
    }
    let signals = try await f.store.signals(planID: plan.id)
    let day = try await f.store.today(at: f.midnight)
    #expect(signals.isEmpty)
    #expect(day.opportunities.isEmpty)
}

@Test(arguments: [PlanStatus.paused, .archived])
func inactivePlansRejectNewStarts(_ status: PlanStatus) async throws {
    let f = try StoreFixture()
    let plan = try await f.makePlan()
    let original = try await f.store.recordStarted(planID: plan.id, at: f.midnight, amount: 1, operationID: "active")
    let tomorrow = f.midnight.addingTimeInterval(86400)
    try await f.store.setPlanStatus(id: plan.id, status: status, at: tomorrow)
    await #expect(throws: HookStoreError.self) {
        try await f.store.recordStarted(planID: plan.id, at: tomorrow, operationID: "inactive")
    }
    let day = try await f.store.today(at: tomorrow)
    #expect(day.opportunities.isEmpty)

    if status == .paused {
        var correction = original
        correction.amount = 2
        try await f.store.saveOpportunity(correction, replacing: original, at: tomorrow)
        let history = try await f.store.opportunity(id: original.id)
        #expect(history?.amount == 2)
    }
}

@Test(arguments: [PlanStatus.paused, .archived])
func inactivePlansRejectRitualStarts(_ status: PlanStatus) async throws {
    let f = try StoreFixture()
    let plan = try await f.makePlan(.event, kind: .ritual)
    try await f.store.setPlanStatus(id: plan.id, status: status, at: f.midnight)
    await #expect(throws: HookStoreError.self) {
        try await f.store.startRitual(planID: plan.id, at: f.midnight, operationID: "ritual")
    }
    let runs = try await f.store.ongoingRuns(planID: plan.id)
    let day = try await f.store.today(at: f.midnight)
    #expect(runs.isEmpty)
    #expect(day.opportunities.isEmpty)
}

@Test func repeatingScheduledStartPreservesPreviouslySetFlags() async throws {
    let f = try StoreFixture()
    let plan = try await f.makePlan()
    let first = try await f.store.recordStarted(planID: plan.id, at: f.midnight, prompted: true,
                                                usedMini: true, usedFallback: true, operationID: "first")
    let second = try await f.store.recordStarted(planID: plan.id, at: f.midnight.addingTimeInterval(60),
                                                 operationID: "second")
    #expect(second.id == first.id)
    let stored = try await f.store.opportunity(id: second.id)
    let row = try #require(stored)
    #expect(row.prompted)
    #expect(row.usedMini)
    #expect(row.usedFallback)
}

@Test func signalsSevenMinutesApartAcrossLocalMidnightBelongToDifferentDays() async throws {
    let f = try StoreFixture()
    let plan = try await f.makePlan(.event)
    let before = f.midnight.addingTimeInterval(23 * 3600 + 55 * 60)
    let after = before.addingTimeInterval(7 * 60)
    let first = try await f.store.receiveSignal(planID: plan.id, source: .shortcut, at: before, operationID: "before")
    let second = try await f.store.receiveSignal(planID: plan.id, source: .shortcut, at: after, operationID: "after")
    let firstID = try #require(first.opportunityID)
    let secondID = try #require(second.opportunityID)
    let yesterday = try await f.store.today(at: before)
    let today = try await f.store.today(at: after)
    #expect(firstID != secondID)
    #expect(yesterday.opportunities.map(\.id) == [firstID])
    #expect(today.opportunities.map(\.id) == [secondID])
}

@Test func confirmingScheduledOpportunityWithMergedSignalMarksItPrompted() async throws {
    let f = try StoreFixture()
    let plan = try await f.makePlan()
    let day = try await f.store.today(at: f.midnight)
    let slot = Opportunity(id: "slot", planID: plan.id, revision: plan.revision, localDay: day.day,
                           origin: .scheduled, occurredAt: f.midnight)
    try await f.store.saveOpportunity(slot, replacing: nil, at: f.midnight)
    let signal = try await f.store.receiveSignal(planID: plan.id, source: .shortcut, at: f.midnight.addingTimeInterval(60),
                                                 operationID: "signal")
    try #require(signal.opportunityID == slot.id)
    try await f.store.recordStarted(planID: plan.id, at: f.midnight.addingTimeInterval(120), operationID: "start")
    let stored = try await f.store.opportunity(id: slot.id)
    let confirmed = try #require(stored)
    #expect(confirmed.outcome == .started)
    #expect(confirmed.prompted)
}

@Test func updatingOpportunityCannotMoveItToAnotherPlan() async throws {
    let f = try StoreFixture()
    let source = try await f.makePlan(.event)
    let destination = try await f.makePlan(.event)
    let original = try await f.store.recordStarted(planID: source.id, at: f.midnight, operationID: "start")
    let moved = Opportunity(id: original.id, planID: destination.id, revision: original.revision,
                            localDay: original.localDay, origin: original.origin, occurredAt: original.occurredAt,
                            outcome: original.outcome, startedAt: original.startedAt, unit: original.unit)
    await #expect(throws: HookStoreError.self) {
        try await f.store.saveOpportunity(moved, replacing: original, at: f.midnight.addingTimeInterval(60))
    }
    let stored = try await f.store.opportunity(id: original.id)
    #expect(stored == original)
}
