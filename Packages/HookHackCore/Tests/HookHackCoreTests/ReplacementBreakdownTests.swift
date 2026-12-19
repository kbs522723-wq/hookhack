import Foundation
import Testing
import HookHackCore

private extension CoreFixture {
    func breakdown(_ records: [Opportunity], kind: PlanKind = .replace,
                   in range: WeekRange? = nil) -> ReplacementBreakdown {
        WeeklyMetrics.calculate(for: plan(kind), in: range ?? week, scheduledDays: [],
                                opportunities: records, calendar: calendar).replacementBreakdown
    }
}

@Test func pauseChoicesCountOnceInEachBreakdown() throws {
    let f = try CoreFixture()
    var original = try f.record("original", .skipped, seconds: 5 * 3600)
    original.oldBehavior = .yes
    original.reliefTag = "退屈"
    var substitute = try f.record("substitute", .started, seconds: 11 * 3600)
    substitute.substitute = .yes
    substitute.reliefTag = "不安"
    var refrain = try f.record("refrain", .started, seconds: 17 * 3600)
    refrain.oldBehavior = .no
    refrain.reliefTag = "疲れ"

    let result = f.breakdown([original, substitute, refrain])
    #expect(result.recordCount == 3)
    #expect(result.byRelief["退屈"]?.oldBehavior == 1)
    #expect(result.byRelief["不安"]?.substitute == 1)
    #expect(result.byRelief["疲れ"]?.refrained == 1)
    #expect(result.byRelief.values.allSatisfy { $0.total == 1 })
    #expect(result.byBand[.morning] == result.byRelief["退屈"])
    #expect(result.byBand[.midday] == result.byRelief["不安"])
    #expect(result.byBand[.evening] == result.byRelief["疲れ"])
    #expect(result.byBand[.lateNight] == nil)
}

@Test func missingReliefAndOverlappingActionsUseRecordCount() throws {
    let f = try CoreFixture()
    var both = try f.record("both", .started, seconds: 1)
    both.oldBehavior = .yes
    both.substitute = .yes
    var substitute = try f.record("substitute", .started, seconds: 2)
    substitute.oldBehavior = .no
    substitute.substitute = .yes
    substitute.reliefTag = ""
    var skipped = try f.record("skipped", .skipped, seconds: 3)
    skipped.oldBehavior = .no
    skipped.reliefTag = "不安"
    let unclassified = try f.record("unclassified", .started, seconds: 4)

    let result = f.breakdown([both, substitute, skipped, unclassified])
    #expect(result.recordCount == 2)
    #expect(result.byRelief.count == 1)
    let counts = try #require(result.byRelief[""])
    #expect(counts.oldBehavior == 1)
    #expect(counts.substitute == 2)
    #expect(counts.refrained == 0)
    #expect(counts.both == 1)
    #expect(result.byBand == [.lateNight: counts])
}

@Test func replacementBandsUseLocalHourAtEachBoundary() throws {
    let f = try CoreFixture()
    let boundaries: [(Int, Int, TimeBand)] = [
        (4, 59, .lateNight), (5, 0, .morning), (10, 59, .morning), (11, 0, .midday),
        (16, 59, .midday), (17, 0, .evening), (22, 59, .evening), (23, 0, .lateNight)
    ]
    for (hour, minute, band) in boundaries {
        var record = try f.record("boundary", .started, seconds: hour * 3600 + minute * 60)
        record.substitute = .yes
        record.startedAt = f.monday
        let result = f.breakdown([record])
        #expect(result.byBand.count == 1)
        #expect(result.byBand[band]?.substitute == 1, "時刻 \(hour):\(minute)")
    }
}

@Test func breakdownRequiresReplacementPlanAndMatchingLocalWeek() throws {
    let f = try CoreFixture()
    var inside = try f.record("inside", .started, seconds: 0)
    inside.oldBehavior = .no
    inside.substitute = .no
    var before = try f.record("before", .started, seconds: -1)
    before.substitute = .yes
    var after = try f.record("after", .skipped, seconds: 7 * 86400)
    after.oldBehavior = .yes
    var other = try f.record("other", .started, seconds: 0, planID: "other")
    other.substitute = .yes
    // 週は localDay で、時間帯は occurredAt で決める。
    inside.occurredAt = before.occurredAt
    before.occurredAt = f.monday
    let records = [before, inside, after, other]
    #expect(f.breakdown(records, kind: .build) == ReplacementBreakdown())
    #expect(f.breakdown(records, kind: .ritual) == ReplacementBreakdown())
    let result = f.breakdown(records)
    #expect(result.recordCount == 1)
    #expect(result.byBand[.lateNight]?.refrained == 1)
    #expect(result.byRelief[""]?.total == 1)
}

@Test func mergedWeeksRankReliefsByTotalThenNameWithMissingLast() throws {
    let f = try CoreFixture()
    func original(_ id: String, _ tag: String?, _ seconds: Int) throws -> Opportunity {
        var record = try f.record(id, .skipped, seconds: seconds)
        record.oldBehavior = .yes
        record.reliefTag = tag
        return record
    }
    let next = try original("next", "う", 7 * 86400)
    let nextWeek = try #require(WeekRange(containing: next.localDay))
    let records = try [
        original("first", "う", 0), original("second", "い", 1), original("third", "あ", 2),
        original("missing", nil, 3), original("empty", "", 4), next
    ]
    var result = f.breakdown(records)
    result.merge(f.breakdown(records, in: nextWeek))
    #expect(result.recordCount == 6)
    #expect(result.byBand[.lateNight]?.oldBehavior == 6)
    #expect(result.byRelief["う"]?.oldBehavior == 2)
    #expect(result.sortedReliefs.map(\.key) == ["う", "あ", "い", ""])
}
