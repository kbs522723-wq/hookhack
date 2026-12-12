import Foundation
import Testing
import HookHackCore

@Test func weeklyMetricsSeparateObservationsFromMissingValues() throws {
    let f = try CoreFixture()
    let plan = f.plan()
    var first = try f.record("a", .started, seconds: 10)
    first.automatic = .yes
    var second = try f.record("b", .started, seconds: 20, prompted: true)
    second.automatic = .partly
    var third = try f.record("c", .started, seconds: 30, prompted: true)
    third.automatic = .no
    let skipped = try f.record("d", .skipped, seconds: 40)
    let unknown = try f.record("e", .unknown, seconds: 50)
    let none = try f.record("f", .none, seconds: 60)
    let other = try f.record("g", .started, seconds: 70, planID: "other")
    let nextWeek = try f.record("h", .started, seconds: 7 * 86400)
    let missing = f.metrics([first, unknown, none], for: plan)
    #expect(missing.amountCount == 0)
    #expect(missing.amountTotal == nil)
    first.amount = 0
    #expect(f.metrics([first], for: plan).amountTotal == 0)
    second.amount = 2.5
    let metrics = f.metrics([none, first, second, skipped, other, third, unknown, nextWeek], for: plan)
    #expect(metrics.scheduled == 7)
    #expect(metrics.opportunities == 4)
    #expect(metrics.started == 3)
    #expect(metrics.skipped == 1)
    #expect(metrics.unknown == 1)
    #expect(metrics.amountTotal == 2.5)
    #expect(metrics.amountCount == 2)
    #expect(metrics.unpromptedStarts == 1)
    #expect(metrics.automaticity == [.yes: 1, .partly: 1, .no: 1])
    #expect(metrics.replacement == nil)
    #expect(f.metrics([], for: f.plan(cue: Cue(kind: .urge))).scheduled == nil)
}

@Test func returnPairsBelongToWeekOfSkipAndUseNextConfirmedRecord() throws {
    let f = try CoreFixture()
    let day = 86400
    let before = try f.record("before", .skipped, seconds: -1)
    let one = try f.record("one", .skipped, seconds: 10)
    let two = try f.record("two", .skipped, seconds: 20)
    let unknown = try f.record("unknown", .unknown, seconds: 25)
    let three = try f.record("three", .started, seconds: 30)
    let sunday = try f.record("sunday", .skipped, seconds: 7 * day - 1)
    let monday = try f.record("monday", .none, seconds: 7 * day)
    let other = try f.record("other", .started, seconds: 7 * day, planID: "other")
    let records = [monday, sunday, three, two, before, one, other, unknown]
    let initial = f.metrics(records, for: f.plan())
    #expect(initial.skipped == 3)
    #expect(initial.returned == 1)
    #expect(initial.didNotReturn == 1)
    #expect(initial.pending == 1)

    let later = try f.record("later", .started, seconds: 9 * day)
    let resolved = f.metrics([later] + records, for: f.plan())
    #expect(resolved.returned == 2)
    #expect(resolved.didNotReturn == 1)
    #expect(resolved.pending == 0)
    #expect(resolved.started == 1)
}

@Test func replacementCountsKeepTheOverlap() throws {
    let f = try CoreFixture()
    var both = try f.record("both", .started, seconds: 1)
    both.oldBehavior = .yes
    both.substitute = .yes
    var old = try f.record("old", .skipped, seconds: 2)
    old.oldBehavior = .yes
    old.substitute = .no
    var substitute = try f.record("sub", .started, seconds: 3)
    substitute.substitute = .yes
    let counts = try #require(f.metrics([both, old, substitute], for: f.plan(.replace)).replacement)
    #expect(counts.oldBehavior == 2)
    #expect(counts.substitute == 2)
    #expect(counts.both == 1)
}

@Test func findingsFollowTableOrderAndRespectThresholds() throws {
    let f = try CoreFixture()
    func finding(_ outcomes: [Outcome], reminders: Bool = false, unprompted: Int = 0) throws -> Finding {
        let records = try outcomes.enumerated().map { index, outcome in
            try f.record(String(index), outcome, seconds: index, prompted: index >= unprompted)
        }
        return Finding.evaluate(f.metrics(records, for: f.plan()), remindersEnabled: reminders)
    }
    #expect(try finding([.skipped, .skipped], reminders: true) == .fewOpportunities)
    #expect(try finding([.started, .skipped, .skipped], reminders: true) == .fewStarts)
    #expect(try finding([.started, .started, .skipped, .skipped], reminders: true) == .difficultyReturning)
    #expect(try finding([.started, .started, .started], reminders: true) == .reminderDependent)
    #expect(try finding([.started, .started, .started, .started, .skipped]) == .stableStarts)
    #expect(try finding([.started, .started, .skipped, .started]) == .none)
    // 戻れた割合も通知なしの割合も、ちょうど半分なら「未満」に入らない。
    #expect(try finding([.started, .started, .skipped, .skipped, .started, .started],
                        reminders: true, unprompted: 2) == .none)
}
