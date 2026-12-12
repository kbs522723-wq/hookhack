import Foundation
import Testing
import HookHackCore

@Test func localDayAndWeekUseTokyoMidnightAndMondayAcrossYears() throws {
    let f = try CoreFixture()
    #expect(f.week.start.description == "2026-12-28")
    #expect(f.week.end.description == "2027-01-03")
    #expect(f.week.days.count == 7)
    #expect(LocalDay(f.monday.addingTimeInterval(-1), calendar: f.calendar)?.description == "2026-12-27")
    let sunday = try #require(LocalDay("2027-01-03"))
    #expect(WeekRange(containing: sunday) == f.week)
    #expect(f.week.start < sunday)
    #expect(LocalDay("2026-02-29") == nil)
    #expect(LocalDay("2027-1-03") == nil)
    #expect(LocalDay("2028-02-29")?.description == "2028-02-29")
    let data = try JSONEncoder().encode(sunday)
    #expect(String(decoding: data, as: UTF8.self) == #""2027-01-03""#)
    let restored = try JSONDecoder().decode(LocalDay.self, from: data)
    #expect(restored == sunday)
}

@Test func schedulesRespectStatusCreationAndWeekdays() throws {
    let f = try CoreFixture()
    let cue = Cue(kind: .time, text: "朝", time: "07:00", weekdays: [1, 3, 7])
    let wednesdayNoon = f.monday.addingTimeInterval(2.5 * 86400)
    var plan = Plan(id: "p", content: f.plan(cue: cue).content, createdAt: wednesdayNoon)
    #expect(Schedule.days(for: plan, in: f.week, calendar: f.calendar) == [f.week.days[2], f.week.end])
    plan.status = .paused
    #expect(Schedule.days(for: plan, in: f.week, calendar: f.calendar).isEmpty)
    plan.status = .archived
    #expect(Schedule.days(for: plan, in: f.week, calendar: f.calendar).isEmpty)

    let daily = f.plan().content
    let selected = Schedule.days(in: f.week) { day in
        if day < f.week.days[1] { return daily }
        if day < f.week.days[4] { return nil }
        return plan.content
    }
    #expect(selected == [f.week.start, f.week.end])
    #expect(Schedule.days(for: f.plan(), in: f.week, calendar: f.calendar) == f.week.days)
    for kind in [CueKind.event, .urge] {
        #expect(Schedule.days(for: f.plan(cue: Cue(kind: kind)), in: f.week, calendar: f.calendar).isEmpty)
    }
}

@Test func thinningSelectsHalfOfScheduledDaysReproducibly() throws {
    let f = try CoreFixture()
    for count in 0...7 {
        let days = Array(f.week.days.prefix(count))
        let selected = Schedule.notificationDays(for: "読書", mode: .thinned, in: f.week, scheduledDays: days)
        #expect(selected.count == (count + 1) / 2)
        #expect(Set(selected).isSubset(of: Set(days)))
        let reordered = Array((days + days).reversed())
        #expect(Schedule.notificationDays(for: "読書", mode: .thinned, in: f.week, scheduledDays: reordered) == selected)
        #expect(Schedule.notificationDays(for: "読書", mode: .every, in: f.week, scheduledDays: reordered) == days)
        #expect(Schedule.notificationDays(for: "読書", mode: .off, in: f.week, scheduledDays: days).isEmpty)
    }
}
