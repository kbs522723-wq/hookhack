import Foundation
import HookHackCore
import Testing

@Test func amountGroupsKeepCountsZeroAndUnitlessRecords() throws {
    let f = try CoreFixture()
    var records = try (0..<5).map { try f.record(String($0), .started, seconds: $0) }
    records[0].amount = 10
    records[0].unit = "ページ"
    records[1].amount = 0
    records[1].unit = "ページ"
    records[2].amount = 30
    records[2].unit = "分"
    records[3].amount = 4
    let amounts = f.metrics(records, for: f.plan()).amountsByUnit
    #expect(amounts.count == 3)
    #expect(amounts["ページ"]?.total == 10 && amounts["ページ"]?.count == 2)
    #expect(amounts["分"]?.total == 30 && amounts["分"]?.count == 1)
    #expect(amounts[""]?.total == 4 && amounts[""]?.count == 1)
}

@Test func weekWithScheduledContentButNoMatchingDaysShowsZero() throws {
    let f = try CoreFixture()
    let plan = f.plan(cue: Cue(kind: .event))
    let metrics = WeeklyMetrics.calculate(for: plan, in: f.week, scheduledDays: [], hadScheduledContent: true, opportunities: [])
    #expect(metrics.scheduled == 0)
}
