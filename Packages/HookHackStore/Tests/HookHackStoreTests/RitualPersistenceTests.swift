import Foundation
import HookHackCore
@testable import HookHackStore
import Testing

private func timedRitual(in store: HookStore, at date: Date) async throws -> RitualRun {
    let content = PlanContent(title: "朝", kind: .ritual, cue: Cue(), firstAction: "呼吸",
                              steps: [RitualStep(id: "breath", title: "呼吸", seconds: 120, essential: true)])
    let plan = try await store.createPlan(content, at: date)
    return try await store.startRitual(planID: plan.id, at: date, operationID: "start")
}

@Test func storedStepsReadBothFormatsWithoutReturnNote() throws {
    let decoder = JSONDecoder()
    let step = #"{"stepID":"a","disposition":"completed","recordedAt":0}"#
    let array = try decoder.decode(StoredStepResults.self, from: Data("[\(step)]".utf8))
    let object = try decoder.decode(StoredStepResults.self, from: Data(#"{"steps":[\#(step)],"elapsed":12}"#.utf8))
    #expect(array.steps.first?.stepID == "a")
    #expect(array.elapsed == nil && array.returnNote == nil)
    #expect(object.steps == array.steps)
    #expect(object.elapsed == 12 && object.returnNote == nil)
}

@Test func returnNoteSurvivesSaveAndArchiveWithoutMovingTheClock() async throws {
    let t = Date(timeIntervalSinceReferenceDate: 0)
    let db = try HookStore(inMemory: .current)
    let run = try await timedRitual(in: db, at: t)
    let paused = try await db.saveRitualRun(run.pausing(at: t + 12), replacing: run)
    try await db.saveRitualRun(paused.savingReturnNote(" 机の上の\n本を開く "), replacing: paused)
    let runs = try await db.ongoingRuns()
    let saved = try #require(runs.first)
    #expect(saved.returnNote == "机の上の 本を開く")
    #expect(saved.stepElapsedAtUpdate == 12)
    #expect(saved.stepElapsed(at: t + 80) == 12)
    let data = try await db.exportJSON()
    let restored = try HookStore(inMemory: .current)
    try await restored.replaceFromJSON(data)
    let imported = try await restored.ongoingRuns()
    #expect(imported == [saved])
    let resumed = try await restored.saveRitualRun(saved.resuming(at: t + 90), replacing: saved)
    #expect(resumed.returnNote == saved.returnNote)
    #expect(resumed.stepElapsed(at: t + 93) == 15)
    let active = try await restored.ongoingRuns()
    #expect(active == [resumed])
    let abandoned = resumed.abandoning(at: t + 94, handoffNote: " 次は\n窓を開ける ")
    try await restored.saveRitualRun(abandoned, replacing: resumed)
    let next = try await restored.startRitual(planID: run.planID, at: t + 95, operationID: "again")
    let handoff = try await restored.previousHandoff(for: next.planID, before: next.startedAt)
    #expect(handoff == "次は 窓を開ける")
    #expect(next.returnNote == nil)
}

@Test func pausedClockSurvivesExportResumeAndAnotherPause() async throws {
    let t = Date(timeIntervalSinceReferenceDate: 0)
    let original = try HookStore(inMemory: .current)
    let run = try await timedRitual(in: original, at: t)
    let paused = try await original.saveRitualRun(run.pausing(at: t + 20), replacing: run)
    let export = try await original.exportJSON()
    let restored = try HookStore(inMemory: .current)
    try await restored.replaceFromJSON(export)
    let afterImport = try await restored.elapsedAtUpdate(for: run.id)
    #expect(afterImport == 20)
    let resumed = try await restored.saveRitualRun(paused.resuming(at: t + 80), replacing: paused)
    let pausedAgain = try await restored.saveRitualRun(resumed.pausing(at: t + 85), replacing: resumed)
    let elapsed = try await restored.elapsedAtUpdate(for: run.id)
    #expect(elapsed == 25)
    let active = try await restored.saveRitualRun(pausedAgain.resuming(at: t + 100), replacing: pausedAgain)
    let done = try await restored.saveRitualRun(active.completingStep(at: t + 110.5), replacing: active)
    #expect(done.results.first?.activeSeconds == 35.5)
    let saved = try await restored.stepResults(planID: run.planID)
    #expect(saved == done.results)
    let data = try await restored.exportJSON()
    try await original.replaceFromJSON(data)
    let imported = try await original.stepResults(planID: run.planID)
    #expect(imported == saved)
}

@Test func untimedStepExcludesPauseAcrossImportAndSkipResetsTheClock() async throws {
    let t = Date(timeIntervalSinceReferenceDate: 0)
    let original = try HookStore(inMemory: .current)
    let content = PlanContent(title: "朝", kind: .ritual, cue: Cue(), firstAction: "窓を開ける",
                              steps: [RitualStep(id: "window", title: "窓を開ける"),
                                      RitualStep(id: "breath", title: "呼吸", seconds: 60)])
    let plan = try await original.createPlan(content, at: t)
    let run = try await original.startRitual(planID: plan.id, at: t, operationID: "untimed")
    try await original.saveRitualRun(run.pausing(at: t + 7), replacing: run)
    let data = try await original.exportJSON()
    let store = try HookStore(inMemory: .current)
    try await store.replaceFromJSON(data)
    let runs = try await store.ongoingRuns(planID: plan.id)
    let paused = try #require(runs.first)
    let active = try await store.saveRitualRun(paused.resuming(at: t + 80), replacing: paused)
    let next = try await store.saveRitualRun(active.skippingStep(at: t + 85), replacing: active)
    try await store.saveRitualRun(next.completingStep(at: t + 89), replacing: next)
    let saved = try await store.stepResults(planID: plan.id)
    #expect(saved.map(\.disposition) == [.skipped, .completed])
    #expect(saved.map(\.activeSeconds) == [12, 4])
    let other = try await store.stepResults(planID: "other")
    #expect(other.isEmpty)
}

@Test func legacyArchiveRestoresTheSeparatePausedClock() async throws {
    let t = Date(timeIntervalSinceReferenceDate: 0)
    let store = try HookStore(inMemory: .current)
    let run = try await timedRitual(in: store, at: t)
    let paused = try await store.saveRitualRun(run.pausing(at: t + 10), replacing: run)
    let resumed = try await store.saveRitualRun(paused.resuming(at: t + 50), replacing: paused)
    try await store.saveRitualRun(resumed.pausing(at: t + 55), replacing: resumed)
    let data = try await store.exportJSON()
    var archive = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    var rows = try #require(archive["runs"] as? [[String: Any]])
    rows[0]["stepElapsedAtUpdate"] = nil
    archive["runs"] = rows
    let legacy = try JSONSerialization.data(withJSONObject: archive)
    try await store.replaceFromJSON(legacy)
    let runs = try await store.ongoingRuns()
    let restored = try #require(runs.first)
    #expect(restored.stepElapsed(at: t + 90) == 15)
    #expect(restored.returnNote == nil)

    // 経過時間だけが別欄にあるデータでも、一手を上書きしない。
    rows[0]["returnNote"] = "窓を開ける"
    archive["runs"] = rows
    let withNote = try JSONSerialization.data(withJSONObject: archive)
    try await store.replaceFromJSON(withNote)
    let updated = try await store.ongoingRuns()
    #expect(updated.first?.returnNote == "窓を開ける")
    #expect(updated.first?.stepElapsedAtUpdate == 15)
}

@Test func completionHandoffAndRecordCommitOrRollBackTogether() async throws {
    let t = Date(timeIntervalSinceReferenceDate: 0)
    let db = try HookStore(inMemory: .current)
    let run = try await timedRitual(in: db, at: t)
    let original = try await db.opportunity(id: run.opportunityID)
    let before = try #require(original)
    var edited = before
    edited.note = "窓を開けた"
    edited.updatedAt = t + 10
    await #expect(throws: HookStoreError.self) {
        try await db.saveCompletionRecord(edited, replacing: before, handoff: "窓", runID: run.id)
    }
    try await db.saveRitualRun(run.completingStep(at: t + 5), replacing: run)
    var corrupt = edited
    corrupt.amount = .infinity
    await #expect(throws: HookStoreError.self) {
        try await db.saveCompletionRecord(corrupt, replacing: before, handoff: "失敗", runID: run.id)
    }
    let initialHandoff = try await db.previousHandoff(for: run.planID, before: t + 10)
    let unchanged = try await db.opportunity(id: before.id)
    #expect(initialHandoff == nil && unchanged == before)
    try await db.saveCompletionRecord(edited, replacing: before, handoff: "本を開く", runID: run.id)
    let saved = try await db.opportunity(id: before.id)
    let next = try await db.previousHandoff(for: run.planID, before: t + 10)
    #expect(saved == edited && next == "本を開く")
    await #expect(throws: HookStoreError.self) {
        try await db.saveCompletionRecord(before, replacing: before, handoff: "古い記録", runID: run.id)
    }
}
