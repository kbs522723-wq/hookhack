import Foundation
import HookHackCore
import HookHackStore
import Testing

private func timedRitual(in store: HookStore, at date: Date) async throws -> RitualRun {
    let content = PlanContent(title: "朝", kind: .ritual, cue: Cue(), firstAction: "呼吸",
                              steps: [RitualStep(id: "breath", title: "呼吸", seconds: 120, essential: true)])
    let plan = try await store.createPlan(content, at: date)
    return try await store.startRitual(planID: plan.id, at: date, operationID: "start")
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
    try await restored.saveRitualRun(resumed.pausing(at: t + 85), replacing: resumed)
    let elapsed = try await restored.elapsedAtUpdate(for: run.id)
    #expect(elapsed == 25)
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
