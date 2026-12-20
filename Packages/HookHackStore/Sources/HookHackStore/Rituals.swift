import Foundation
import HookHackCore

public struct RitualCompletion: Identifiable, Sendable {
    public let run: RitualRun
    public let record: Opportunity
    public var id: String { run.id }
}

extension HookStore {
    @discardableResult
    public func startRitual(planID: String, opportunityID: String? = nil, prompted: Bool = false,
                            at date: Date, operationID: String) throws -> RitualRun {
        try activePlanCommand("startRitual", planID: planID, operationID: operationID, at: date) { plan in
            let preferred = try opportunityID.map { try required(Opportunity.self, id: $0) }
            if let preferred, preferred.planID != planID { throw HookStoreError("別の計画の機会です") }
            let item = try startOpportunity(plan: plan, at: date, preferred: preferred, prompted: prompted)
            guard let run = RitualRun.start(id: UUID().uuidString, plan: plan, opportunityID: item.id, at: date) else {
                throw HookStoreError("開始できる儀式の手順がありません")
            }
            try db.insert(run)
            return run
        }
    }

    public func ongoingRuns(planID: String? = nil) throws -> [RitualRun] {
        let clause = "WHERE state IN ('running','paused')"
        let order = " ORDER BY updated_at DESC, id"
        if let planID {
            return try db.records(RitualRun.self, clause + " AND plan_id = ?" + order, [.text(planID)])
        }
        return try db.records(RitualRun.self, clause + order)
    }

    public func ritualRun(id: String) throws -> RitualRun? {
        try db.records(RitualRun.self, "WHERE id = ?", [.text(id)]).first
    }

    public func advanceRitual(_ run: RitualRun, to next: RitualRun, operationID: String? = nil) throws -> RitualCompletion? {
        guard next != run else { return nil }
        var finish: RitualCompletion?
        if next.state == .finished {
            guard let row = try opportunity(id: next.opportunityID) else { throw CocoaError(.coderReadCorrupt) }
            finish = RitualCompletion(run: next, record: row)
        }
        try saveRitualRun(next, replacing: run, operationID: operationID)
        return finish
    }

    /// ボタンに渡した進行を使う。再送でも、控えを作った時点ではなく現在の実行を返す。
    public func advanceRitual(runID: String, showing progress: RitualStepProgress,
                              action: RitualStepAction, at date: Date) throws -> RitualRun? {
        let operationID = ["ritualStep", runID, String(progress.currentIndex), String(progress.resultCount),
                           progress.state.rawValue, progress.version, action.rawValue].joined(separator: ":")
        var current = try ritualRun(id: runID)
        while let run = current {
            let next = action.applyingFromActivity(to: run, showing: progress, at: date)
            guard next != run else { return run }
            do {
                _ = try advanceRitual(run, to: next, operationID: operationID)
                return try ritualRun(id: runID)
            } catch let error as HookStoreError {
                // 別の接続が先に保存した。進行が同じ一手の編集だけなら、編集後の値に適用する。
                current = try ritualRun(id: runID)
                guard current != run else { throw error }
            }
        }
        return nil
    }

    @discardableResult
    public func saveRitualRun(_ run: RitualRun, replacing previous: RitualRun, operationID: String? = nil) throws -> RitualRun {
        try command("saveRitualRun", operationID: operationID, at: run.updatedAt) {
            let stored = try required(RitualRun.self, id: run.id)
            guard stored == previous else { throw HookStoreError("儀式の進行が更新されています。読み直してください") }
            guard stored.state == .running || stored.state == .paused,
                  run.steps == stored.steps, run.planID == stored.planID, run.revision == stored.revision,
                  run.opportunityID == stored.opportunityID, run.startedAt == stored.startedAt,
                  run.results.starts(with: stored.results), run.currentIndex >= stored.currentIndex else {
                throw HookStoreError("儀式の開始時の手順や記録済みの進行は変更できません")
            }
            try run.validateProgress()
            try db.update(run, id: run.id)
            return run
        }
    }

    public func stepResults(planID: String) throws -> [StepResult] {
        try db.rows("SELECT results FROM ritual_run WHERE plan_id = ? ORDER BY rowid DESC", [.text(planID)])
            .flatMap { try $0.json("results", as: StoredStepResults.self).steps }
    }

    public func previousHandoff(for planID: String, before date: Date) throws -> String? {
        try db.records(RitualRun.self, """
            WHERE plan_id = ? AND ended_at <= ? AND state IN ('finished', 'abandoned')
            ORDER BY ended_at DESC, rowid DESC LIMIT 1
            """, [.text(planID), .date(date)]).first?.handoffNote
    }

    public func saveCompletionRecord(_ row: Opportunity, replacing previous: Opportunity,
                                     handoff: String, runID: String) throws {
        try db.transaction(write: true) {
            guard row.id == previous.id, row.planID == previous.planID,
                  try required(Opportunity.self, id: row.id) == previous else {
                throw HookStoreError("記録が更新されています。開き直してください。")
            }
            let changed = try db.execute("""
                UPDATE ritual_run SET handoff_note = ?1 WHERE id = ?2 AND opportunity_id = ?3
                AND plan_id = ?4 AND state = 'finished' AND (handoff_note IS NULL OR handoff_note = ?1)
                """, [.text(handoff), .text(runID), .text(row.id), .text(row.planID)])
            guard changed == 1 else { throw HookStoreError("終了した儀式の記録を更新できません") }
            try db.update(row, id: row.id)
        }
        notifyChange()
    }

    @discardableResult
    public func endRitual(id: String, at date: Date, handoffNote: String? = nil, operationID: String? = nil) throws -> RitualRun {
        try command("endRitual", operationID: operationID, at: date) {
            let current = try required(RitualRun.self, id: id)
            let ended = current.abandoning(at: date, handoffNote: handoffNote)
            try db.update(ended, id: ended.id)
            return ended
        }
    }
}

extension RitualRun {
    func validateProgress() throws {
        guard !steps.isEmpty, (0...steps.count).contains(currentIndex) else { throw HookStoreError("儀式の手順位置が不正です") }
        if let elapsed = stepElapsedAtUpdate {
            guard currentStep != nil, elapsed.isFinite, elapsed >= 0 else { throw HookStoreError("経過時間が不正です") }
        }
        let terminal = state == .finished || state == .abandoned
        guard terminal == (endedAt != nil), (state == .finished) == (currentIndex == steps.count) else {
            throw HookStoreError("儀式の終了状態が手順位置と一致しません")
        }
        let visited = steps.prefix(currentIndex)
        // 短縮前に通った任意手順だけが結果に残る。手順名や ID の重複には依存しない。
        var optionalResults = results.count - visited.filter(\.essential).count
        var remaining = results[...]
        for step in visited {
            if shortened && !step.essential {
                if optionalResults <= 0 { continue }
                optionalResults -= 1
            }
            guard remaining.first?.stepID == step.id else { throw HookStoreError("儀式の手順に対応する結果がありません") }
            remaining = remaining.dropFirst()
        }
        guard remaining.isEmpty else { throw HookStoreError("儀式の手順と結果が一致しません") }
    }
}
