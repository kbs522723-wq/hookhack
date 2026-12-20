import Foundation
import HookHackCore
import Testing

@Test func reviewSeparatesStartsAndUsesOnlyTheCurrentUnit() throws {
    let f = try CoreFixture()
    var first = try f.record("a", .started, seconds: 1, prompted: true)
    first.amount = 1.5
    first.unit = "ページ"
    var second = try f.record("b", .started, seconds: 2)
    second.amount = 2
    second.unit = "ページ"
    var third = try f.record("c", .started, seconds: 3, prompted: true)
    third.amount = 0
    third.unit = "分"
    var fourth = try f.record("d", .started, seconds: 4, prompted: true)
    fourth.amount = 10
    let skipped = try f.record("e", .skipped, seconds: 5, prompted: true)
    let metrics = f.metrics([first, second, third, fourth, skipped], for: f.plan())
    let week = ReviewWeek(range: f.week, metrics: metrics, reflection: nil)
    #expect(week.promptedStarts == 3)
    #expect(week.metrics.unpromptedStarts == 1)
    #expect(week.amount(for: "ページ") == 3.5)
    #expect(week.amount(for: "分") == 0)
    #expect(week.amount(for: "回") == nil)
    #expect(week.amount(for: nil) == nil)
    #expect(week.amount(for: "") == nil)
    #expect(week.amount(for: "  ") == nil)
    #expect(week.average == nil)
}

@Test func reviewAverageRequiresFourAnswersWithinScale() throws {
    let f = try CoreFixture()
    func average(_ scores: [Int]) -> Double? {
        let reflection = Reflection(id: "r", planID: "p", weekStart: f.week.start,
                                    srbai: ReflectionAnswers(scores), createdAt: f.monday)
        return ReviewWeek(range: f.week, metrics: f.metrics([], for: f.plan()), reflection: reflection).average
    }
    #expect(average([1, 2, 3, 7]) == 3.25)
    #expect(average([1, 2, 3]) == nil)
    #expect(average([0, 2, 3, 4]) == nil)
    #expect(average([1, 2, 3, 8]) == nil)
}

@Test func reviewTrendIncludesCreationWeekInLocalTimeAndStopsAtSelectedWeek() throws {
    let f = try CoreFixture()
    let weeks = try reviewWeeks(f, notes: Array(repeating: nil, count: 13))
    let trend = weeks[...].trend(since: f.monday, calendar: f.calendar)
    #expect(trend.count == 12)
    #expect(trend.first?.range == weeks[1].range)
    #expect(trend.last?.range == weeks[12].range)

    // 東京で月曜の午前0時は、UTCでは前の日曜。
    let monday = try #require(f.calendar.date(byAdding: .day, value: 14, to: f.monday))
    let previous = weeks.dropLast().trend(since: monday, calendar: f.calendar)
    #expect(previous.first?.range == weeks[2].range)
    #expect(previous.last?.range == weeks[11].range)
    let sunday = monday.addingTimeInterval(-1)
    #expect(weeks[...].trend(since: sunday, calendar: f.calendar).first?.range == weeks[1].range)
    #expect(weeks.prefix(2).trend(since: monday, calendar: f.calendar).isEmpty)
}

@Test func reviewCarriesOnlyTheImmediatelyPrecedingNote() throws {
    let f = try CoreFixture()
    let weeks = try reviewWeeks(f, notes: ["前のメモ", nil, " \n ", " 本を机に置く ", "今週のメモ"])
    #expect(weeks[...].carryover?.start == weeks[3].range.start)
    #expect(weeks[...].carryover?.note == "本を机に置く")
    #expect(weeks.dropLast().carryover?.note == nil)
    #expect(weeks.prefix(3).carryover?.note == nil)
    #expect(weeks.prefix(2).carryover?.note == "前のメモ")
    #expect(weeks.prefix(1).carryover?.note == nil)
    #expect(weeks.prefix(0).carryover?.note == nil)
}

private func reviewWeeks(_ f: CoreFixture, notes: [String?]) throws -> [ReviewWeek] {
    let metrics = f.metrics([], for: f.plan())
    return try notes.enumerated().map { index, note in
        let start = try #require(f.week.start.adding(days: index * 7))
        let range = try #require(WeekRange(containing: start))
        let reflection = note.map {
            Reflection(id: String(index), planID: "p", weekStart: start, changeNote: $0, createdAt: f.monday)
        }
        return ReviewWeek(range: range, metrics: metrics, reflection: reflection)
    }
}
