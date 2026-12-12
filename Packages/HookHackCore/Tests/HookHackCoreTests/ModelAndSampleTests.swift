import Foundation
import Testing
import HookHackCore

@Test func planContentDecodesOldKeysAndRoundTripsAllFields() throws {
    let decoder = JSONDecoder()
    let old = Data(#"{"title":"読書","cue":{"text":"夜"},"steps":[{"id":"a","title":"開く"}],"futureKey":1}"#.utf8)
    let content = try decoder.decode(PlanContent.self, from: old)
    #expect(content == PlanContent(title: "読書", kind: .build, cue: Cue(text: "夜"), firstAction: "",
                                   steps: [RitualStep(id: "a", title: "開く")]))
    let empty = try decoder.decode(PlanContent.self, from: Data("{}".utf8))
    #expect(empty == PlanContent(title: "", kind: .build, cue: Cue(), firstAction: ""))
    let oldSteps = Data(#"{"steps":[{"title":"一つ目"},{"title":"二つ目"}]}"#.utf8)
    let migrated = try decoder.decode(PlanContent.self, from: oldSteps)
    #expect(migrated.steps.map(\.id) == ["legacy-step-0", "legacy-step-1"])
    let full = PlanContent(title: "本", kind: .replace,
                           cue: Cue(kind: .time, text: "夜", time: "21:05", weekdays: [1, 7]),
                           firstAction: "開く", miniAction: "触る", fallbackCue: "翌朝", environment: ["枕元"],
                           enjoyment: "挿絵", unit: "ページ", oldBehavior: "動画", relief: "気晴らし",
                           strategies: [.substitute, .friction, .notice],
                           steps: [RitualStep(id: "a", title: "手順", seconds: 3, essential: true)],
                           reminder: .thinned)
    let data = try JSONEncoder().encode(full)
    let decoded = try decoder.decode(PlanContent.self, from: data)
    #expect(decoded == full)
}

@Test func reflectionKeepsFourAnswersSeparateFromAutomaticity() throws {
    #expect(ReflectionAnswers([1, 2, 3]) == nil)
    let answers = try #require(ReflectionAnswers([1, 2, 3, 4]))
    #expect(answers.average == 2.5)
    let data = try JSONEncoder().encode(answers)
    #expect(String(decoding: data, as: UTF8.self) == "[1,2,3,4]")
    let decoded = try JSONDecoder().decode(ReflectionAnswers.self, from: data)
    #expect(decoded == answers)
}

@Test func sampleUsesOnlyReferenceAndCalendarAndLinksThreeWeeksOfRecords() throws {
    let f = try CoreFixture()
    let reference = f.monday.addingTimeInterval(23 * 3600)
    let sample = try #require(SampleData.make(reference: reference, calendar: f.calendar))
    #expect(sample == SampleData.make(reference: reference, calendar: f.calendar))
    #expect(sample.plans.map(\.content.title) == ["読書", "動画", "寝る準備"])
    #expect(sample.plans.map(\.kind) == [.build, .replace, .ritual])
    #expect(sample.plans.last?.content.steps.count == 3)
    #expect(Set(sample.opportunities.map(\.localDay)).count == 21)
    #expect(sample.opportunities.map(\.localDay).min()?.description == "2026-12-08")
    #expect(sample.opportunities.map(\.localDay).max() == f.week.start)
    #expect(Set(sample.opportunities.map(\.id)).count == sample.opportunities.count)
    for record in sample.opportunities {
        let plan = try #require(sample.plans.first { $0.id == record.planID })
        #expect(record.revision == plan.revision)
        #expect(record.occurredAt >= plan.createdAt && record.occurredAt <= reference)
        #expect(record.localDay == LocalDay(record.occurredAt, calendar: f.calendar))
    }
    let morning = try #require(SampleData.make(reference: f.monday, calendar: f.calendar))
    #expect(morning.opportunities.allSatisfy { $0.occurredAt <= f.monday })
}
