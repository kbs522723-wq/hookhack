import Foundation
import HookHackCore
import Testing

@Test func breakReminderUsesTheSelectionTimeAndRunIdentity() {
    let selection = Date(timeIntervalSinceReferenceDate: 123.5)
    #expect(RitualBreak.five.fireDate(from: selection) == selection + 300)
    #expect(RitualBreak.ten.fireDate(from: selection) == selection + 600)
    #expect(RitualBreak.fifteen.fireDate(from: selection) == selection + 900)
    #expect(RitualBreak.category == "hook.break")
    #expect(RitualBreak.identifier(for: "abc") == "hook.break.abc")
}

@Test func laterIsAvailableOnceOnTheNotificationDay() throws {
    let f = try CoreFixture()
    var plan = f.plan(cue: Cue(kind: .time, time: "08:00"))
    plan.content.reminder = .every
    func decision(_ day: LocalDay, used: Bool = false, logged: Bool = false, deferred: Bool = false) -> ReminderDecision {
        ReminderDecision.resolve(.later, notificationDay: day, today: f.week.days[1], now: f.monday.addingTimeInterval(86400),
                                 plan: plan, recordedToday: logged, alreadyDeferred: used, isDeferredNotification: deferred)
    }
    #expect(decision(f.week.days[1]) == .deferUntil(f.monday.addingTimeInterval(86400 + 1800)))
    #expect(decision(f.week.start) == .ignore)
    #expect(decision(f.week.days[1], used: true) == .ignore)
    #expect(decision(f.week.days[1], logged: true) == .ignore)
    #expect(decision(f.week.days[1], deferred: true) == .ignore)
}

@Test(arguments: [ReminderAction.started, .noneToday])
func yesterdayNotificationRecordsOnlyOnAnUnconfirmedResponseDay(_ action: ReminderAction) throws {
    let f = try CoreFixture()
    let today = f.week.days[1]
    func decision(recorded: Bool) -> ReminderDecision {
        ReminderDecision.resolve(action, notificationDay: f.week.start, today: today, now: f.monday.addingTimeInterval(86400),
            plan: f.plan(), recordedToday: recorded, alreadyDeferred: false, isDeferredNotification: false)
    }
    #expect(decision(recorded: false) == .record(action == .started ? .started : .none, today))
    #expect(decision(recorded: true) == .ignore)
}

@Test func responseIdentityDistinguishesRequestAndDeliveryButReplaysTheSameTap() throws {
    let f = try CoreFixture()
    let id = ReminderAction.started.operationID(identifier: "normal", delivered: f.monday)
    #expect(id == ReminderAction.started.operationID(identifier: "normal", delivered: f.monday))
    #expect(id != ReminderAction.started.operationID(identifier: "deferred", delivered: f.monday))
    #expect(id != ReminderAction.started.operationID(identifier: "normal", delivered: f.monday.addingTimeInterval(0.5)))
    #expect(id != ReminderAction.noneToday.operationID(identifier: "normal", delivered: f.monday))
}

@Test func deferredReminderDisplacesTheFarthestOrdinaryReservation() throws {
    let f = try CoreFixture()
    let regular = (1...60).map { index in
        PlannedNotification(planID: "p\(index)", day: f.week.start, date: f.monday.addingTimeInterval(Double(index * 60)))
    }
    let later = PlannedNotification(planID: "later", day: f.week.start, date: f.monday.addingTimeInterval(1800), deferred: true)
    let kept = NotificationSchedule.reservations(regular: regular, deferred: [later])
    #expect(kept == [later] + Array(regular.dropLast()))
    let original = PlannedNotification(planID: later.planID, day: later.day, date: f.monday)
    let replaced = NotificationSchedule.reservations(regular: [original] + regular, deferred: [later])
    #expect(replaced == kept)
    let withBreaks = NotificationSchedule.reservations(regular: regular, deferred: [later], pendingBreaks: 2)
    #expect(withBreaks == Array(kept.dropLast(2)))
    let full = NotificationSchedule.reservations(regular: regular, deferred: [later],
                                                 pendingBreaks: NotificationSchedule.limit + 1)
    #expect(full.isEmpty)
}

@Test(arguments: [false, true])
func cleanupRemovesDeletedPausedRecordedAndInvalidRequestsEvenWhenDenied(_ authorized: Bool) throws {
    let f = try CoreFixture()
    func timed(_ id: String, status: PlanStatus = .active) -> Plan {
        var content = f.plan(cue: Cue(kind: .time, time: "08:00")).content
        content.reminder = .every
        return Plan(id: id, status: status, content: content, createdAt: f.monday)
    }
    let slots = NotificationSchedule.upcoming(plans: [timed("paused", status: .paused), timed("done"), timed("active")],
                                               recordedToday: ["done"], now: f.monday, calendar: f.calendar)
    func id(_ plan: String) -> String { PlannedNotification(planID: plan, day: f.week.start, date: f.monday).identifier }
    let valid = id("active")
    let invalid = try #require(slots.first { $0.day == f.week.days[1] }?.identifier)
    let obsolete: Set<String> = [id("deleted"), id("paused"), id("done"), invalid]
    let desired = Set(slots.map(\.identifier))
    let delta = NotificationSchedule.changes(desired: desired, pending: obsolete.union([valid]),
                                            matching: [valid], invalid: [invalid], authorized: authorized)
    #expect(delta.remove == obsolete)
    #expect(delta.schedule == (authorized ? desired.subtracting([valid]) : []))
}

@Test func deferredCleanupUsesCurrentPlanStatusAndTheDayItWillFire() throws {
    let f = try CoreFixture()
    let tuesday = f.monday.addingTimeInterval(86400)
    var enabled = f.plan(cue: Cue(kind: .time))
    enabled.content.reminder = .every
    let overnight = PlannedNotification(planID: enabled.id, day: f.week.start, date: tuesday.addingTimeInterval(60), deferred: true)
    func keep(_ plans: [Plan], recorded: Set<String> = []) -> [PlannedNotification] {
        NotificationSchedule.eligibleDeferrals([overnight], plans: plans, recordedToday: recorded,
                                              today: f.week.days[1], now: tuesday, calendar: f.calendar)
    }
    #expect(keep([enabled]) == [overnight])
    #expect(keep([enabled], recorded: [enabled.id]).isEmpty)
    var paused = enabled
    paused.status = .paused
    #expect(keep([paused]).isEmpty)
    #expect(keep([]).isEmpty)
}

@Test(arguments: [false, true])
func switchingOffCancelsRegularAndDeferredRequests(_ authorized: Bool) throws {
    let f = try CoreFixture()
    var plan = f.plan(cue: Cue(kind: .time, time: "08:00"))
    plan.content.reminder = .every
    func regular() -> [PlannedNotification] {
        NotificationSchedule.upcoming(plans: [plan], recordedToday: [], now: f.monday, calendar: f.calendar)
    }
    let later = PlannedNotification(planID: plan.id, day: f.week.start,
                                    date: f.monday.addingTimeInterval(1800), deferred: true)
    func deferred() -> [PlannedNotification] {
        NotificationSchedule.eligibleDeferrals([later], plans: [plan], recordedToday: [],
                                              today: f.week.start, now: f.monday, calendar: f.calendar)
    }
    let ordinary = try #require(regular().first { $0.day == f.week.days[1] })
    #expect(deferred() == [later])
    let pending: Set<String> = [ordinary.identifier, later.identifier]

    plan.content.reminder = .off
    #expect(regular().isEmpty)
    #expect(deferred().isEmpty)
    let slots = NotificationSchedule.reservations(regular: regular(), deferred: deferred())
    let changes = NotificationSchedule.changes(desired: Set(slots.map(\.identifier)), pending: pending,
                                               matching: [], invalid: [], authorized: authorized)
    #expect(changes.remove == pending)
    #expect(changes.schedule.isEmpty)
    let decision = ReminderDecision.resolve(.later, notificationDay: f.week.start, today: f.week.start,
        now: f.monday, plan: plan, recordedToday: false, alreadyDeferred: false, isDeferredNotification: false)
    #expect(decision == .ignore)
}
