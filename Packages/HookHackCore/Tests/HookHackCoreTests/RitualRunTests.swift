import Foundation
import Testing
import HookHackCore

@Test func ritualUsesSnapshotAndCanResumeItsShortenedStepsAfterDecoding() throws {
    let f = try CoreFixture()
    #expect(RitualRun.start(id: "empty", plan: f.plan(.ritual), opportunityID: "op", at: f.monday) == nil)
    var plan = f.plan(.ritual, steps: [
        RitualStep(id: "a", title: "最初"),
        RitualStep(id: "b", title: "省略候補"),
        RitualStep(id: "c", title: "残す", essential: true),
        RitualStep(id: "d", title: "任意"),
        RitualStep(id: "e", title: "最後", essential: true)
    ])
    let snapshot = plan.content.steps
    let start = try #require(RitualRun.start(id: "run", plan: plan, opportunityID: "op", at: f.monday))
    plan.content.steps = []
    plan.revision += 1
    let t1 = f.monday.addingTimeInterval(1)
    let t2 = f.monday.addingTimeInterval(2)
    #expect(start.currentStep?.id == "a")
    #expect(start.steps == snapshot)
    #expect(start.revision == 1)
    let skipped = start.skippingStep(at: t1)
    #expect(skipped.currentStep?.id == "b")
    #expect(skipped.results == [StepResult(stepID: "a", disposition: .skipped, recordedAt: t1)])
    let paused = skipped.pausing(at: t1)
    #expect(paused.state == .paused)
    #expect(paused.completingStep(at: t2) == paused)
    let short = paused.shortening(at: t1)
    #expect(short.shortened)
    #expect(short.state == .paused)
    #expect(short.currentStep?.id == "c")
    let data = try JSONEncoder().encode(short)
    let restored = try JSONDecoder().decode(RitualRun.self, from: data)
    #expect(restored == short)
    let resumed = restored.resuming(at: t2)
    #expect(resumed.state == .running)
    let last = resumed.completingStep(at: t2)
    #expect(last.currentStep?.id == "e")
    let finished = last.completingStep(at: t2)
    #expect(finished.state == .finished)
    #expect(finished.currentStep == nil)
    #expect(finished.endedAt == t2)
    #expect(finished.steps == snapshot)
    #expect(finished.results.map(\.stepID) == ["a", "c", "e"])
    #expect(finished.results.map(\.disposition) == [.skipped, .completed, .completed])
    #expect(finished.skippingStep(at: t2) == finished)
    #expect(finished.abandoning(at: t2) == finished)
}

@Test func abandonmentPreservesPartialResultsAndShorteningCanFinishRun() throws {
    let f = try CoreFixture()
    let plan = f.plan(.ritual, steps: [
        RitualStep(id: "a", title: "必須", essential: true), RitualStep(id: "b", title: "任意")
    ])
    let start = try #require(RitualRun.start(id: "run", plan: plan, opportunityID: "op", at: f.monday))
    let time = f.monday.addingTimeInterval(60)
    let partial = start.completingStep(at: time)
    let abandoned = partial.pausing(at: time).abandoning(at: time, handoffNote: "明日へ")
    #expect(abandoned.state == .abandoned)
    #expect(abandoned.handoffNote == "明日へ")
    #expect(abandoned.endedAt == time)
    #expect(abandoned.results == partial.results)
    #expect(abandoned.resuming(at: time) == abandoned)
    #expect(partial.shortening(at: time).state == .finished)
    #expect(partial.skippingStep(at: time).state == .finished)
    #expect(start.shortening(at: time).currentStep?.id == "a")
}
