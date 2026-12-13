import Foundation
import HookHackCore
import Testing

private func timed(_ id: String, _ fixture: CoreFixture, mode: ReminderMode = .every) -> Plan {
    let cue = Cue(kind: .time, text: "朝", time: "08:05")
    return Plan(id: id, content: PlanContent(title: id, kind: .build, cue: cue,
                                             firstAction: "本を開く", reminder: mode), createdAt: fixture.monday)
}

@Test func notificationsCoverFourteenLocalDaysAcrossWeeks() throws {
    let f = try CoreFixture()
    let now = try #require(f.calendar.date(byAdding: .day, value: 5, to: f.monday))
    let start = try #require(LocalDay(now, calendar: f.calendar))
    let plan = timed("daily", f)
    let due = NotificationSchedule.upcoming(plans: [plan], recordedToday: [], now: now, calendar: f.calendar)
    #expect(due.count == 14)
    #expect(due.first?.day == start)
    #expect(due.last?.day.description == "2027-01-15")
    #expect(Set(due.map(\.identifier)).count == 14)
    #expect(due.allSatisfy { f.calendar.component(.hour, from: $0.date) == 8 && f.calendar.component(.minute, from: $0.date) == 5 })
    let first = try #require(due.first)
    let after = NotificationSchedule.upcoming(plans: [plan], recordedToday: [], now: first.date, calendar: f.calendar)
    #expect(after == Array(due.dropFirst()))
    let recorded = NotificationSchedule.upcoming(plans: [plan], recordedToday: [plan.id], now: now, calendar: f.calendar)
    #expect(recorded == after)
}

@Test func notificationFiltersAndThinningUsePlanSchedule() throws {
    let f = try CoreFixture()
    var thinned = timed("thin", f, mode: .thinned)
    thinned.content.cue.weekdays = [1, 3, 5]
    var paused = timed("paused", f)
    paused.status = .paused
    var archived = timed("archived", f)
    archived.status = .archived
    var wrongKind = timed("routine", f)
    wrongKind.content.cue.kind = .routine
    var invalid = timed("invalid", f)
    invalid.content.cue.time = "24:00"
    let plans = [thinned, paused, archived, wrongKind, invalid, timed("off", f, mode: .off)]
    let slots = NotificationSchedule.upcoming(plans: plans, recordedToday: [], now: f.monday, calendar: f.calendar)
    #expect(slots.allSatisfy { $0.planID == thinned.id })
    let nextDate = try #require(f.calendar.date(byAdding: .day, value: 7, to: f.monday))
    let nextWeek = try #require(WeekRange(containing: nextDate, calendar: f.calendar))
    let expected = [f.week, nextWeek].flatMap { week in
        Schedule.notificationDays(for: thinned.id, mode: .thinned, in: week,
                                  scheduledDays: Schedule.days(for: thinned, in: week, calendar: f.calendar))
    }
    #expect(slots.map(\.day) == expected)
}

@Test func nearestSixtyHaveStableIdentifiersAndOrder() throws {
    let f = try CoreFixture()
    let plans = (0..<8).map { timed("plan-\($0)", f) }
    let slots = NotificationSchedule.upcoming(plans: plans, recordedToday: [], now: f.monday, calendar: f.calendar)
    #expect(slots.count == 60)
    #expect(slots == slots.sorted { ($0.date, $0.planID) < ($1.date, $1.planID) })
    #expect(slots.last?.day.description == "2027-01-04")
    #expect(slots == NotificationSchedule.upcoming(plans: Array(plans.reversed()), recordedToday: [],
                                                   now: f.monday, calendar: f.calendar))
}

@Test func nonexistentLocalTimeIsSkippedAtTheSpringTransition() throws {
    var local = Calendar(identifier: .gregorian)
    local.timeZone = try #require(TimeZone(identifier: "America/New_York"))
    let start = try #require(local.date(from: DateComponents(year: 2026, month: 3, day: 7)))
    let plan = Plan(id: "spring", content: PlanContent(title: "朝", kind: .build,
        cue: Cue(kind: .time, time: "02:30"), firstAction: "窓を開ける", reminder: .every), createdAt: start)
    let due = NotificationSchedule.upcoming(plans: [plan], recordedToday: [], now: start, calendar: local)
    #expect(due.count == 13)
    #expect(!due.contains { $0.day.description == "2026-03-08" })
    #expect(due.allSatisfy { local.component(.hour, from: $0.date) == 2 })
}
