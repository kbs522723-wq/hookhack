import Foundation
import HookHackCore
import HookHackStore
import SQLite3
import Testing

private let monday = Date(timeIntervalSinceReferenceDate: 0)

private var utc: Calendar {
    var calendar = Calendar(identifier: .iso8601)
    calendar.timeZone = .gmt
    return calendar
}

private func content(_ kind: CueKind = .routine) -> PlanContent {
    PlanContent(title: "読書", kind: .build, cue: Cue(kind: kind, text: "夕食のあと"),
                firstAction: "本を開く", unit: "ページ")
}

private var ritual: PlanContent {
    PlanContent(title: "就寝", kind: .ritual, cue: Cue(kind: .event, text: "寝る前"), firstAction: "片付ける",
                steps: [RitualStep(id: "a", title: "机を片付ける"), RitualStep(id: "b", title: "消灯", essential: true)])
}

private func withFile(_ body: (URL) async throws -> Void) async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    try await body(dir.appendingPathComponent("store.sqlite"))
}

@Test func reopensWithExactValuesAndResumesTheOriginalSteps() async throws {
    try await withFile { url in
        let first = try HookStore(fileURL: url, calendar: utc)
        let plan = try await first.createPlan(ritual, at: monday)
        let run = try await first.startRitual(planID: plan.id, at: monday, operationID: "start")
        let next = run.completingStep(at: monday.addingTimeInterval(10)).pausing(at: monday.addingTimeInterval(20))
        try await first.saveRitualRun(next, replacing: run)
        var edited = ritual
        edited.steps.removeLast()
        let current = try await first.editPlan(id: plan.id, content: edited, at: monday.addingTimeInterval(30))
        await first.close()

        let reopened = try HookStore(fileURL: url, calendar: utc)
        let fetched = try await reopened.plan(id: plan.id)
        let runs = try await reopened.ongoingRuns(planID: plan.id)
        #expect(fetched == current)
        #expect(runs == [next])
        let saved = try #require(runs.first)
        #expect(saved.currentStep?.id == "b")
        #expect(saved.revision == plan.revision)
        await #expect(throws: HookStoreError.self) {
            try await reopened.saveRitualRun(next, replacing: run)
        }
        let finished = saved.resuming(at: monday.addingTimeInterval(30)).completingStep(at: monday.addingTimeInterval(40))
        try await reopened.saveRitualRun(finished, replacing: saved)
        let ongoing = try await reopened.ongoingRuns()
        #expect(ongoing.isEmpty)
        await reopened.close()
    }
}

@Test func dailyHistoryUsesEndOfLocalDayAndPreservesRecordUnits() async throws {
    var tokyo = utc
    tokyo.timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
    let store = try HookStore(inMemory: tokyo)
    let week = try #require(WeekRange(containing: monday, calendar: tokyo))
    let plan = try await store.createPlan(content(), at: monday)
    let logged = try await store.recordStarted(planID: plan.id, at: monday, amount: 4, operationID: "first")
    let tuesdayMidnight = monday.addingTimeInterval(15 * 3600)
    var newContent = content()
    newContent.unit = "分"
    let edit = try await store.editPlan(id: plan.id, content: newContent, at: tuesdayMidnight)
    let paused = try await store.setPlanStatus(id: plan.id, status: .paused, at: tuesdayMidnight.addingTimeInterval(86400))
    let resumed = try await store.setPlanStatus(id: plan.id, status: .active, at: tuesdayMidnight.addingTimeInterval(3 * 86400))
    let revisionNumbers: [Int] = [plan.revision, edit.revision, paused.revision, resumed.revision]
    let expectedRevisionNumbers: [Int] = [1, 2, 3, 4]
    #expect(revisionNumbers == expectedRevisionNumbers)
    let versions = try await store.revisionsByDay(planID: plan.id, in: week)
    #expect(versions[week.start]?.version.content.unit == "ページ")
    #expect(versions[week.days[1]]?.version.content.unit == "分")
    #expect(versions[week.days[2]]?.status == .paused)
    #expect(Schedule.days(in: week) { versions[$0]?.activeContent } == [0, 1, 4, 5, 6].map { week.days[$0] })
    let old = try await store.opportunity(id: logged.id)
    let original = try await store.planRevision(planID: plan.id, revision: logged.revision)
    #expect(old == logged)
    #expect(original?.version.content.unit == old?.unit)
}

@Test(arguments: [CueKind.routine, .time, .event, .urge])
func startsRespectScheduleAndReplayTheFirstResult(_ kind: CueKind) async throws {
    let store = try HookStore(inMemory: utc)
    let plan = try await store.createPlan(content(kind), at: monday)
    let first = try await store.recordStarted(planID: plan.id, at: monday, amount: 1, operationID: "one")
    let later = monday.addingTimeInterval(120)
    let second = try await store.recordStarted(planID: plan.id, at: later, amount: 3, usedMini: true,
                                               usedFallback: true, operationID: "two")
    let replay = try await store.recordStarted(planID: plan.id, at: later, amount: 99, operationID: "one")
    #expect(replay == first)
    #expect((first.id == second.id) == kind.hasSchedule)
    let today = try await store.today(at: monday)
    #expect(today.activePlans == [plan])
    #expect(today.opportunities.count == (kind.hasSchedule ? 1 : 2))
    #expect(today.opportunities.last == second)
    #expect(second.origin == (kind.hasSchedule ? OpportunityOrigin.scheduled : .fallback))
}

@Test func signalsMergeOnlyUnknownCandidatesAndTestOnlyChangesBinding() async throws {
    let store = try HookStore(inMemory: utc)
    let plan = try await store.createPlan(content(.event), at: monday)
    let binding = try await store.addBinding(planID: plan.id, source: .shortcut, label: "机", at: monday)
    let trial = try await store.receiveSignal(planID: plan.id, source: .shortcut, bindingID: binding.id,
                                              at: monday, isTest: true, operationID: "trial")
    let empty = try await store.today(at: monday)
    let bound = try await store.bindings(planID: plan.id)
    let testSignals = try await store.signals(planID: plan.id)
    #expect(trial.opportunityID == nil && empty.opportunities.isEmpty && testSignals.isEmpty)
    #expect(bound.first?.lastTestAt == monday)

    func signal(_ seconds: Double, _ op: String) async throws -> Signal {
        try await store.receiveSignal(planID: plan.id, source: .shortcut, bindingID: binding.id,
                                      at: monday.addingTimeInterval(seconds), operationID: op)
    }
    let first = try await signal(0, "a")
    let edge = try await signal(600, "b")
    let outside = try await signal(601, "c")
    #expect(first.opportunityID == edge.opportunityID && outside.opportunityID != first.opportunityID)
    let replay = try await signal(602, "a")
    #expect(replay == first)
    let candidateID = try #require(outside.opportunityID)
    let candidate = try await store.opportunity(id: candidateID)
    var edited = try #require(candidate)
    edited.outcome = .skipped
    edited.note = "あとで\u{0}読む"
    edited.usedEnjoyment = true
    edited.automatic = .partly
    edited.reliefTag = "休憩"
    edited.oldBehavior = .yes
    edited.substitute = .no
    let correction = try await store.saveOpportunity(edited, replacing: candidate, at: monday.addingTimeInterval(602))
    let fetched = try await store.opportunity(id: candidateID)
    #expect(correction == fetched)
    let next = try await signal(603, "d")
    #expect(next.opportunityID != outside.opportunityID)
    let rows = try await store.signals(planID: plan.id)
    #expect(rows.count == 4)
    try await store.deleteOpportunity(id: candidateID, at: monday)
    let remaining = try await store.signals(planID: plan.id)
    #expect(remaining.count == 4)
    #expect(remaining.first(where: { $0.id == outside.id })?.opportunityID == nil)
    try await store.setBindingEnabled(id: binding.id, enabled: false, at: monday)
    await #expect(throws: HookStoreError.self) { try await signal(605, "disabled") }
    let replayAfterDisable = try await signal(605, "a")
    #expect(replayAfterDisable == first)
}

@Test func archiveRoundTripsAllTablesAndRejectsInvalidReplacement() async throws {
    let store = try HookStore(inMemory: utc)
    let plan = try await store.createPlan(ritual, at: monday)
    let binding = try await store.addBinding(planID: plan.id, source: .control, label: "夜", at: monday)
    let sig = try await store.receiveSignal(planID: plan.id, source: .control, bindingID: binding.id,
                                            at: monday, operationID: "signal")
    try await store.setBindingEnabled(id: binding.id, enabled: false, at: monday)
    let run = try await store.startRitual(planID: plan.id, opportunityID: sig.opportunityID, at: monday, operationID: "run")
    let note = try await store.addScratchNote("あとで", runID: run.id, at: monday)
    try await store.resolveScratchNote(id: note.id, at: monday.addingTimeInterval(1))
    let week = try #require(WeekRange(containing: monday, calendar: utc))
    let initial = try await store.saveReflection(planID: plan.id, in: week, answers: nil, changeNote: "照明", at: monday)
    let revised = try await store.saveReflection(planID: plan.id, in: week, answers: ReflectionAnswers([1, 2, 3, 4]),
                                                 changeNote: "灯り", at: monday.addingTimeInterval(2))
    #expect(initial.id == revised.id && revised.createdAt == initial.createdAt)
    let ended = try await store.endRitual(id: run.id, at: monday.addingTimeInterval(3), handoffNote: "あと1つ")
    #expect(ended.state == .abandoned)
    let data = try await store.exportJSON()
    let destination = try HookStore(inMemory: utc)
    let counts = try await destination.inspectImport(data)
    let importCounts: [Int] = [counts.plans, counts.revisions, counts.bindings, counts.signals, counts.opportunities,
                               counts.runs, counts.reflections, counts.scratchNotes, counts.receipts]
    let expectedImportCounts: [Int] = [1, 1, 1, 1, 1, 1, 1, 1, 2]
    #expect(importCounts == expectedImportCounts)
    let restored = try await destination.replaceFromJSON(data)
    #expect(restored == counts)
    let replay = try await destination.startRitual(planID: plan.id, at: monday, operationID: "run")
    #expect(replay == run)
    let exported = try await destination.exportJSON()
    #expect(data == exported)

    var invalid = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    var records = try #require(invalid["opportunities"] as? [[String: Any]])
    records[0]["revision"] = 99
    invalid["opportunities"] = records
    let dangling = try JSONSerialization.data(withJSONObject: invalid)
    for bad in [Data("{".utf8), dangling] {
        await #expect(throws: (any Error).self) { try await destination.inspectImport(bad) }
        await #expect(throws: (any Error).self) { try await destination.replaceFromJSON(bad) }
        let after = try await destination.exportJSON()
        #expect(after == data)
    }
    try await destination.deletePlan(id: plan.id, at: monday)
    let deleted = try await destination.exportJSON()
    let left = try await destination.inspectImport(deleted)
    let leftCounts: [Int] = [left.plans, left.revisions, left.bindings, left.signals, left.opportunities,
                             left.runs, left.reflections]
    let expectedLeftCounts: [Int] = [0, 0, 0, 0, 0, 0, 0]
    #expect(leftCounts == expectedLeftCounts)
    let notes = try await destination.scratchNotes()
    #expect(notes.count == 1 && notes.first?.runID == nil)
}

@Test func twoConnectionsAdvanceTheSameActivityDisplayOnlyOnce() async throws {
    try await withFile { url in
        let app = try HookStore(fileURL: url, calendar: utc)
        let intent = try HookStore(fileURL: url, calendar: utc)
        var content = ritual
        content.steps.append(RitualStep(id: "c", title: "眠る"))
        let plan = try await app.createPlan(content, at: monday)
        let run = try await app.startRitual(planID: plan.id, at: monday, operationID: "start")
        async let first = intent.advanceRitual(runID: run.id, showing: run.stepProgress, action: .complete, at: monday + 1)
        async let second = app.advanceRitual(runID: run.id, showing: run.stepProgress, action: .complete, at: monday + 2)
        let (a, b) = try await (first, second)
        let saved = try await app.ongoingRuns()
        #expect(a == b && a == saved.first)
        #expect(saved.first?.results.map(\.stepID) == ["a"])
        #expect(saved.first?.currentStep?.id == "b")
    }
}

@Test func twoConnectionsSerializeChangesAndShareNotifications() async throws {
    try await withFile { url in
        let a = try HookStore(fileURL: url, calendar: utc)
        let b = try HookStore(fileURL: url, calendar: utc)
        let stream = await a.changes()
        let plan = try await b.createPlan(content(), at: monday)
        // 終点を持つ購読で、通知の欠落をテストの無期限待ちにしない。
        let notified = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await _ in stream { return true }
                return false
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(2))
                return false
            }
            let first = await group.next()
            group.cancelAll()
            return first == true
        }
        #expect(notified)
        let another = try await a.createPlan(content(.event), at: monday)
        let order = try await b.reorderPlans([another.id, plan.id], at: monday)
        let sorted = try await a.plans()
        #expect(sorted.map(\.id) == order)

        async let startA = a.recordStarted(planID: plan.id, at: monday, operationID: "shared")
        async let startB = b.recordStarted(planID: plan.id, at: monday, operationID: "shared")
        let results = try await (startA, startB)
        #expect(results.0 == results.1)
        let status = try await a.setPlanStatus(id: another.id, status: .paused, at: monday)
        let edit = try await b.editPlan(id: another.id, content: content(.urge), at: monday)
        #expect(edit.status == .paused && edit.revision == status.revision + 1)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<12 {
                let writer = index.isMultiple(of: 2) ? a : b
                group.addTask {
                    _ = try await writer.addScratchNote("メモ \(index)", at: monday)
                }
            }
            try await group.waitForAll()
        }
        let notes = try await b.scratchNotes()
        #expect(Set(notes.map(\.text)).count == 12)
        let items = try await a.today(at: monday)
        #expect(items.opportunities == [results.0])
        let paused = try await b.plans(status: .paused)
        #expect(paused == [edit])
        await a.close()
        await b.close()
    }
}

@Test func scheduledSlotCanBeConfirmedButCannotBeDuplicated() async throws {
    let store = try HookStore(inMemory: utc)
    let plan = try await store.createPlan(content(), at: monday)
    let day = try #require(LocalDay(monday, calendar: utc))
    func slot(_ id: String) -> Opportunity {
        Opportunity(id: id, planID: plan.id, revision: plan.revision, localDay: day, origin: .scheduled,
                    occurredAt: monday, outcome: .skipped)
    }
    let original = try await store.saveOpportunity(slot("slot"), replacing: nil, at: monday)
    await #expect(throws: HookStoreError.self) {
        try await store.saveOpportunity(slot("duplicate"), replacing: nil, at: monday)
    }
    let started = try await store.recordStarted(planID: plan.id, at: monday.addingTimeInterval(10), operationID: "start")
    #expect(started.id == original.id && started.outcome == .started)
    await #expect(throws: HookStoreError.self) {
        try await store.saveOpportunity(original, replacing: original, at: monday)
    }
    let items = try await store.opportunities(in: day...day)
    #expect(items == [started])
}

@Test func schemaCreationFailureLeavesTheOriginalDatabaseIntact() async throws {
    try await withFile { url in
        var raw: OpaquePointer?
        let code = sqlite3_open(url.path, &raw)
        defer { sqlite3_close_v2(raw) }
        let handle = try #require(raw)
        try #require(code == SQLITE_OK)
        try #require(sqlite3_exec(handle, "CREATE TABLE signal(original TEXT)", nil, nil, nil) == SQLITE_OK)
        try #require(sqlite3_exec(handle, "INSERT INTO signal VALUES ('original')", nil, nil, nil) == SQLITE_OK)
        #expect(throws: HookStoreError.self) { try HookStore(fileURL: url) }
        func scalar(_ sql: String) throws -> Int32 {
            var stmt: OpaquePointer?
            let status = sqlite3_prepare_v2(handle, sql, -1, &stmt, nil)
            defer { sqlite3_finalize(stmt) }
            try #require(status == SQLITE_OK)
            try #require(sqlite3_step(stmt) == SQLITE_ROW)
            return sqlite3_column_int(stmt, 0)
        }
        let version = try scalar("PRAGMA user_version")
        let tables = try scalar("SELECT count(*) FROM sqlite_schema WHERE type = 'table'")
        let originals = try scalar("SELECT count(*) FROM signal WHERE original = 'original'")
        #expect(version == 0 && tables == 1 && originals == 1)
    }
}
