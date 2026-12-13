import Foundation
import HookHackCore
import Testing

@Test func weeklyAmountDoesNotAddPagesToMinutes() throws {
    let f = try CoreFixture()
    var plan = f.plan()
    plan.content.unit = "ページ"
    let pages = Opportunity(id: "monday", planID: plan.id, revision: plan.revision, localDay: f.week.start,
                            origin: .scheduled, occurredAt: f.monday, outcome: .started, amount: 10, unit: plan.content.unit)

    plan.content.unit = "分"
    plan.revision += 1
    plan.updatedAt = f.monday.addingTimeInterval(86400)
    let minutes = Opportunity(id: "wednesday", planID: plan.id, revision: plan.revision, localDay: f.week.days[2],
                              origin: .scheduled, occurredAt: f.monday.addingTimeInterval(2 * 86400),
                              outcome: .started, amount: 30, unit: plan.content.unit)

    let metrics = f.metrics([pages, minutes], for: plan)
    #expect(f.metrics([pages], for: plan).amountTotal == 10)
    #expect(f.metrics([minutes], for: plan).amountTotal == 30)
    #expect(metrics.amountTotal != 40)
}

@Test func eventWeekKeepsNoScheduleAfterSwitchToTimeCue() throws {
    let f = try CoreFixture()
    var plan = f.plan(cue: Cue(kind: .event))
    let historicalDays = Schedule.days(for: plan, in: f.week, calendar: f.calendar)

    plan.content.cue = Cue(kind: .time, time: "20:00")
    plan.revision += 1
    plan.updatedAt = f.monday.addingTimeInterval(7 * 86400)

    let metrics = WeeklyMetrics.calculate(for: plan, in: f.week, scheduledDays: historicalDays, opportunities: [])
    #expect(metrics.scheduled == nil)
}
