import Foundation
import HookHackCore
@testable import HookHackStore
import Testing

private let date = Date(timeIntervalSinceReferenceDate: 0)

private func content(_ title: String, next: String? = nil) -> PlanContent {
    PlanContent(title: title, kind: .build, cue: Cue(text: "夕食後"), firstAction: "本を開く", nextPlanID: next)
}

@Test func creatingAndEditingRejectCyclesInsideTheWrite() async throws {
    let store = try HookStore(inMemory: .current)
    let b = try await store.createPlan(content("B", next: "new"), at: date)
    do {
        try await store.createPlan(content("A", next: b.id), id: "new", at: date)
        Issue.record("新規作成で A → B → A を保存できた")
    } catch let error as HookStoreError {
        #expect(error.message == "この組み合わせは元の計画に戻る")
    }
    let rejected = try await store.plan(id: "new")
    #expect(rejected == nil)

    let a = try await store.createPlan(content("A"), id: "new", at: date)
    let c = try await store.createPlan(content("C", next: b.id), at: date)
    try await store.setPlanStatus(id: b.id, status: .archived, at: date)
    try await store.setPlanStatus(id: c.id, status: .paused, at: date)
    for targetID in [a.id, c.id] {
        do {
            try await store.editPlan(id: a.id, content: content("A", next: targetID), at: date)
            Issue.record("編集で元の計画に戻るつながりを保存できた")
        } catch let error as HookStoreError {
            #expect(error.message == "この組み合わせは元の計画に戻る")
        }
    }
    let unchanged = try await store.plan(id: a.id)
    let missingRevision = try await store.planRevision(planID: a.id, revision: 2)
    #expect(unchanged == a)
    #expect(missingRevision == nil)
}

@Test func legacyPlanAndRevisedLinkRoundTripWithoutRevisingOnTargetDeletion() async throws {
    let legacy = Data(#"{"title":"読書","kind":"build","firstAction":"本を開く"}"#.utf8)
    let original = try JSONDecoder().decode(PlanContent.self, from: legacy)
    #expect(original.nextPlanID == nil)
    let store = try HookStore(inMemory: .current)
    let a = try await store.createPlan(original, at: date)
    let b = try await store.createPlan(content("B"), at: date)
    let c = try await store.createPlan(content("C"), at: date)
    var draft = original
    draft.nextPlanID = b.id
    let first = try await store.editPlan(id: a.id, content: draft, expectedRevision: a.revision, at: date)
    draft.nextPlanID = c.id
    let second = try await store.editPlan(id: a.id, content: draft, expectedRevision: first.revision, at: date)
    #expect(first.revision == a.revision + 1)
    #expect(second.revision == first.revision + 1)

    let archive = try await store.exportJSON()
    let copy = try HookStore(inMemory: .current)
    try await copy.replaceFromJSON(archive)
    let old = try await copy.planRevision(planID: a.id, revision: a.revision)
    let previous = try await copy.planRevision(planID: a.id, revision: first.revision)
    let current = try await copy.plan(id: a.id)
    #expect(old?.version.content == original)
    #expect(previous?.version.content.nextPlanID == b.id)
    #expect(current?.content.nextPlanID == c.id)
    #expect(current == second)
    try await copy.deletePlan(id: c.id, at: date)
    let afterDelete = try await copy.plan(id: a.id)
    #expect(afterDelete == second)
}

@Test func importingACycleStillOffersJustOneStepWithoutChangingWeeklyCounts() async throws {
    let store = try HookStore(inMemory: .current)
    let b = try await store.createPlan(content("B", next: "placeholder"), at: date)
    let a = try await store.createPlan(content("A"), at: date)
    let started = try await store.recordStarted(planID: a.id, at: date, operationID: "start")
    try await store.editPlan(id: a.id, content: content("A", next: b.id), at: date)
    // 現在の計画と版の履歴の両方で、B の先を A に差し替えた書き出しを読み込む。
    let archive = try await store.exportJSON()
    let cyclic = String(decoding: archive, as: UTF8.self).replacingOccurrences(of: "placeholder", with: a.id)
    let copy = try HookStore(inMemory: .current)
    try await copy.replaceFromJSON(Data(cyclic.utf8))
    let before = try await copy.today(at: date)
    let suggestions = PlanChain.suggestions(on: before.day, plans: before.activePlans,
                                           opportunities: before.opportunities, runs: before.ongoingRuns,
                                           hiddenPlanIDs: [])
    #expect(suggestions.map(\.target.id) == [b.id])
    #expect(suggestions.first?.target.content.nextPlanID == a.id)
    let after = try await copy.today(at: date)
    let signals = try await copy.signals(planID: b.id)
    #expect(signals.isEmpty)
    #expect(after.opportunities == [started])
    #expect(WeeklyMetrics.startCounts(after.opportunities) == WeeklyMetrics.startCounts(before.opportunities))
}
