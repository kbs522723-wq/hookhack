import Foundation
import Testing
import HookHackCore

@Test func returnNoteFitsOneLineAndIgnoresBlankInput() {
    #expect(RitualRun.oneLine(nil) == nil)
    #expect(RitualRun.oneLine(" \t\r\n　\n") == nil)
    #expect(RitualRun.oneLine("　机の上の \r\n \n 本を開く\t") == "机の上の 本を開く")
    #expect(RitualRun.oneLine("a  b\u{2028}c") == "a  b c")
}

@Test func scratchLineHandlesParagraphBreaksAndPreservesInnerSpaces() {
    let line = RitualRun.oneLine("電池を買う\u{0085}　\u{2029} 単3\t4本")
    #expect(line == "電池を買う 単3\t4本")
    #expect(RitualRun.oneLine(line) == line)
}

@Test func scratchNoteSelectsOnlyOneRunningOrPausedRitual() throws {
    let f = try CoreFixture()
    let plan = f.plan(.ritual, steps: [RitualStep(id: "step", title: "本を開く")])
    let t = f.monday
    let first = try #require(RitualRun.start(id: "a", plan: plan, opportunityID: "one", at: t))
    let second = try #require(RitualRun.start(id: "b", plan: plan, opportunityID: "two", at: t))
    let paused = second.pausing(at: t + 1)
    let finished = first.completingStep(at: t + 1)
    let abandoned = second.abandoning(at: t + 1)
    let automatic = ScratchNote.CaptureTarget.automatic
    #expect(automatic.runID(in: []) == nil)
    #expect(automatic.runID(in: [finished, abandoned]) == nil)
    #expect(automatic.runID(in: [first]) == first.id)
    #expect(automatic.runID(in: [finished, paused]) == paused.id)
    #expect(automatic.runID(in: [first, second]) == nil)
    #expect(automatic.runID(in: [first, paused]) == nil)
    #expect(automatic.runID(in: [first.pausing(at: t + 1), paused]) == nil)
    let presented = ScratchNote.CaptureTarget.presented(first.id)
    #expect(presented.runID(in: [paused, first]) == first.id)
    #expect(presented.runID(in: [paused, finished]) == nil)
    #expect(ScratchNote.CaptureTarget.presented(nil).runID(in: [paused]) == nil)
}

@Test func returnNoteBelongsToOneStepAndTakesPriorityOverHandoff() throws {
    let f = try CoreFixture()
    let t = f.monday
    let plan = f.plan(.ritual, steps: [
        RitualStep(id: "a", title: "机を拭く"),
        RitualStep(id: "b", title: "本を開く", essential: true)
    ])
    let run = try #require(RitualRun.start(id: "run", plan: plan, opportunityID: "op", at: t))
    #expect(run.stepPrompt(previousHandoff: "前回") == .previous("前回"))
    let paused = run.pausing(at: t + 5).savingReturnNote(" 布を取る\n")
    #expect(paused.stepPrompt(previousHandoff: "前回") == nil)
    #expect(paused.savingReturnNote("　").returnNote == nil)
    let resumed = paused.resuming(at: t + 60)
    #expect(resumed.stepPrompt(previousHandoff: "前回") == .returning("布を取る"))
    #expect(resumed.pausing(at: t + 61).returnNote == "布を取る")
    #expect(resumed.completingStep(at: t + 62).returnNote == nil)
    let skipped = resumed.skippingStep(at: t + 62)
    #expect(skipped.returnNote == nil)
    #expect(skipped.stepPrompt(previousHandoff: "前回") == nil)
    #expect(paused.shortening(at: t + 30).returnNote == nil)
    let same = skipped.pausing(at: t + 63).savingReturnNote("しおり").shortening(at: t + 64)
    #expect(same.returnNote == "しおり")
    let last = same.resuming(at: t + 65)
    #expect(last.stepPrompt(previousHandoff: "前回") == .returning("しおり"))
    #expect(last.completingStep(at: t + 66).returnNote == nil)
    #expect(same.abandoning(at: t + 66).returnNote == nil)
}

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
    let skipped = RitualStepAction.skip.applying(to: start, at: t1)
    #expect(skipped.currentStep?.id == "b")
    #expect(skipped.results == [StepResult(stepID: "a", disposition: .skipped, recordedAt: t1, activeSeconds: 1)])
    let paused = RitualStepAction.pause.applying(to: skipped, at: t1)
    #expect(paused.state == .paused)
    #expect(RitualStepAction.complete.applying(to: paused, at: t2) == paused)
    let short = paused.shortening(at: t1)
    #expect(short.shortened)
    #expect(short.state == .paused)
    #expect(short.currentStep?.id == "c")
    let data = try JSONEncoder().encode(short)
    let restored = try JSONDecoder().decode(RitualRun.self, from: data)
    #expect(restored == short)
    let resumed = RitualStepAction.resume.applying(to: restored, at: t2)
    #expect(resumed.state == .running)
    let last = RitualStepAction.complete.applying(to: resumed, at: t2)
    #expect(last.currentStep?.id == "e")
    let finished = RitualStepAction.complete.applying(to: last, at: t2)
    #expect(finished.state == .finished)
    #expect(finished.currentStep == nil)
    #expect(finished.endedAt == t2)
    #expect(finished.steps == snapshot)
    #expect(finished.results.map(\.stepID) == ["a", "c", "e"])
    #expect(finished.results.map(\.disposition) == [.skipped, .completed, .completed])
    #expect(finished.skippingStep(at: t2) == finished)
    #expect(finished.abandoning(at: t2) == finished)
}

@Test func activityRequiresTheDisplayedIndexResultCountStateAndVersion() throws {
    let f = try CoreFixture()
    let t = f.monday
    let plan = f.plan(.ritual, steps: [RitualStep(id: "a", title: "机"), RitualStep(id: "b", title: "本")])
    let run = try #require(RitualRun.start(id: "run", plan: plan, opportunityID: "op", at: t))
    let progress = run.stepProgress
    let mismatches = [
        RitualStepProgress(currentIndex: 1, resultCount: 0, state: .running, version: progress.version),
        RitualStepProgress(currentIndex: 0, resultCount: 1, state: .running, version: progress.version),
        RitualStepProgress(currentIndex: 0, resultCount: 0, state: .paused, version: progress.version),
        RitualStepProgress(currentIndex: 0, resultCount: 0, state: .running, version: "old")
    ]
    for stale in mismatches {
        #expect(RitualStepAction.complete.applyingFromActivity(to: run, showing: stale, at: t + 2) == run)
    }
    let next = RitualStepAction.complete.applyingFromActivity(to: run, showing: progress, at: t + 2)
    #expect(next == run.completingStep(at: t + 2))
    let last = try #require(RitualActivityState(run: next, showName: true))
    #expect(last.isLastStep && last.showName && last.index == 2)
    #expect(RitualStepAction.skip.applyingFromActivity(to: next, showing: last.progress, at: t + 3) == next)
    let done = RitualStepAction.complete.applying(to: next, at: t + 3)
    #expect(RitualActivityState(run: done, showName: true) == nil)
}

@Test func activityCountsOnlyRemainingShortenedStepsAndFreezesTheClock() throws {
    let f = try CoreFixture()
    let t = f.monday
    let plan = f.plan(.ritual, steps: [
        RitualStep(id: "a", title: "任意"),
        RitualStep(id: "b", title: "呼吸", seconds: 60, essential: true),
        RitualStep(id: "c", title: "任意")
    ])
    let run = try #require(RitualRun.start(id: "run", plan: plan, opportunityID: "op", at: t))
    let initial = try #require(RitualActivityState(run: run, showName: false))
    #expect(!initial.isLastStep && initial.total == 3 && initial.endsAt == nil)
    let short = run.shortening(at: t + 1)
    let last = try #require(RitualActivityState(run: short, showName: false))
    #expect(last.isLastStep && last.index == 1 && last.total == 1)
    #expect(last.progress.currentIndex == 1 && last.progress.resultCount == 0)
    #expect(last.endsAt == t + 61 && last.pausedSeconds == nil)
    #expect(RitualStepAction.complete.applyingFromActivity(to: short, showing: last.progress, at: t + 2) == short)
    let paused = RitualStepAction.pause.applyingFromActivity(to: short, showing: last.progress, at: t + 11.5)
        .savingReturnNote("机に戻る")
    let frozen = try #require(RitualActivityState(run: paused, showName: false))
    #expect(frozen.paused && frozen.isLastStep && !frozen.showName)
    #expect(frozen.endsAt == nil && frozen.pausedSeconds == 50)
    let data = try JSONEncoder().encode(frozen)
    #expect(!String(decoding: data, as: UTF8.self).contains("机に戻る"))
    let decoded = try JSONDecoder().decode(RitualActivityState.self, from: data)
    #expect(decoded == frozen)
    let resumed = RitualStepAction.resume.applyingFromActivity(to: paused, showing: decoded.progress, at: t + 90)
    let ticking = try #require(RitualActivityState(run: resumed, showName: false))
    #expect(ticking.endsAt == t + 139.5 && ticking.pausedSeconds == nil && !ticking.paused)
    #expect(resumed.returnNote == "机に戻る")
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
    let shortened = partial.pausing(at: time).savingReturnNote("任意の手順").shortening(at: time)
    #expect(shortened.state == .finished)
    #expect(shortened.returnNote == nil)
    #expect(partial.shortening(at: time).state == .finished)
    #expect(partial.skippingStep(at: time).state == .finished)
    #expect(start.shortening(at: time).currentStep?.id == "a")
}

@Test func stepResultReadsLegacyJSONAndRejectsInvalidSeconds() throws {
    let decoder = JSONDecoder()
    let old = Data(#"{"stepID":"a","disposition":"completed","recordedAt":0}"#.utf8)
    let legacy = try decoder.decode(StepResult.self, from: old)
    #expect(legacy.activeSeconds == nil)
    let invalid = Data(#"{"stepID":"a","disposition":"completed","recordedAt":0,"activeSeconds":"Infinity"}"#.utf8)
    let recovered = try decoder.decode(StepResult.self, from: invalid)
    #expect(recovered == legacy)
    decoder.nonConformingFloatDecodingStrategy = .convertFromString(
        positiveInfinity: "Infinity", negativeInfinity: "-Infinity", nan: "NaN"
    )
    for value in ["-1", #""Infinity""#, #""-Infinity""#, #""NaN""#] {
        let json = #"{"stepID":"a","disposition":"completed","recordedAt":0,"activeSeconds":\#(value)}"#
        let result = try decoder.decode(StepResult.self, from: Data(json.utf8))
        #expect(result.activeSeconds == nil)
    }
    for seconds in [-1.0, Double.infinity, -Double.infinity, Double.nan] {
        let result = StepResult(stepID: "a", disposition: .completed, recordedAt: legacy.recordedAt, activeSeconds: seconds)
        #expect(result.activeSeconds == nil)
    }
}

@Test func stepMediansUseOnlyTheNewestFiveTimedCompletionsPerCurrentStep() {
    let t = Date(timeIntervalSinceReferenceDate: 0)
    func result(_ id: String, _ time: TimeInterval, _ seconds: Double?,
                _ disposition: StepResult.Disposition = .completed) -> StepResult {
        StepResult(stepID: id, disposition: disposition, recordedAt: t + time, activeSeconds: seconds)
    }
    let steps = ["odd", "even", "few", "many", "empty"].map { RitualStep(id: $0, title: $0) }
    let results = [
        result("odd", 1, 0), result("odd", 2, 20), result("odd", 3, 10.5),
        result("even", 1, 99), result("even", 2, 20), result("even", 3, 21), result("even", 4, 1),
        result("few", 1, 1), result("few", 2, 2), result("few", 3, nil), result("few", 4, 3, .skipped),
        result("many", 7, 90), result("many", 2, 2), result("many", 3, 70), result("many", 6, 30),
        result("many", 5, 50), result("many", 1, 1), result("many", 4, 10),
        result("many", 8, nil), result("many", 9, 1, .skipped),
        result("removed", 1, 1), result("removed", 2, 2), result("removed", 3, 3)
    ]
    let actual = StepActualTime.medians(for: steps, results: results)
    #expect(actual["odd"]?.seconds == 11)
    #expect(actual["odd"]?.sampleCount == 3)
    #expect(actual["even"]?.seconds == 21)
    #expect(actual["even"]?.sampleCount == 4)
    #expect(actual["many"]?.seconds == 50)
    #expect(actual["many"]?.sampleCount == 5)
    #expect(actual["few"] == nil)
    #expect(actual["empty"] == nil)
    #expect(actual["removed"] == nil)
}

@Test func shorteningKeepsTimeOnlyWhenTheCurrentStepRemains() throws {
    let f = try CoreFixture()
    let plan = f.plan(.ritual, steps: [
        RitualStep(id: "a", title: "必須", essential: true), RitualStep(id: "b", title: "任意"),
        RitualStep(id: "c", title: "必須", essential: true)
    ])
    let t = f.monday
    let run = try #require(RitualRun.start(id: "run", plan: plan, opportunityID: "op", at: t))
    let same = run.shortening(at: t + 5).completingStep(at: t + 8)
    #expect(same.results.first?.activeSeconds == 8)
    let next = run.completingStep(at: t + 2).pausing(at: t + 5).shortening(at: t + 10)
    let finished = next.resuming(at: t + 30).completingStep(at: t + 34)
    #expect(finished.results.map(\.stepID) == ["a", "c"])
    #expect(finished.results.last?.activeSeconds == 4)
}
