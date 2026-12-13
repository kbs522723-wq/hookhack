import Foundation
import HookHackCore

extension HookStore {
    @discardableResult
    public func startRitual(planID: String, opportunityID: String? = nil, prompted: Bool = false,
                            at date: Date, operationID: String) throws -> RitualRun {
        try command("startRitual", operationID: operationID, at: date) {
            let plan = try required(Plan.self, id: planID)
            let item: Opportunity
            if let opportunityID {
                var existing = try required(Opportunity.self, id: opportunityID)
                guard existing.planID == planID else { throw HookStoreError("別の計画の機会です") }
                existing.outcome = .started
                existing.startedAt = existing.startedAt ?? date
                existing.updatedAt = date
                if prompted { existing.prompted = true }
                try db.update(existing, id: existing.id)
                item = existing
            } else {
                item = try startOpportunity(plan: plan, at: date, prompted: prompted)
            }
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
            var elapsed: TimeInterval = 0
            if run.currentStep?.seconds != nil, run.currentIndex == stored.currentIndex {
                let fallback = max(0, stored.updatedAt.timeIntervalSince(stored.results.last?.recordedAt ?? stored.startedAt))
                elapsed = try elapsedAtUpdate(for: stored.id) ?? fallback
                if stored.state == .running { elapsed += max(0, run.updatedAt.timeIntervalSince(stored.updatedAt)) }
            }
            try db.update(run, id: run.id)
            if run.currentStep?.seconds != nil { try writeElapsed(elapsed, for: run) }
            return run
        }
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
