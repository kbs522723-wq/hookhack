import Foundation
import HookHackCore

extension HookStore {
    public func plans(status: PlanStatus? = nil) throws -> [Plan] {
        if let status {
            return try db.records(Plan.self, "WHERE status = ? ORDER BY sort, id", [.text(status.rawValue)])
        }
        return try db.records(Plan.self, "ORDER BY sort, id")
    }

    public func plan(id: String) throws -> Plan? {
        try db.records(Plan.self, "WHERE id = ?", [.text(id)]).first
    }

    public func planRevision(planID: String, revision: Int) throws -> StoredPlanRevision? {
        try db.records(StoredPlanRevision.self, "WHERE plan_id = ? AND revision = ?",
                       [.text(planID), .int(revision)]).first
    }

    public func revisionsByDay(planID: String, in week: WeekRange) throws -> [LocalDay: StoredPlanRevision] {
        var iso = Calendar(identifier: .iso8601)
        iso.timeZone = calendar.timeZone
        return try db.transaction(write: false) {
            var history: [LocalDay: StoredPlanRevision] = [:]
            for day in week.days {
                let parts = DateComponents(year: day.year, month: day.month, day: day.day)
                guard let date = iso.date(from: parts), LocalDay(date, calendar: iso) == day,
                      let end = iso.dateInterval(of: .day, for: date)?.end else { continue }
                // その日の最後に有効な版。翌日ちょうどの変更は翌日に属する。
                history[day] = try db.records(StoredPlanRevision.self, """
                    WHERE plan_id = ? AND valid_from < ? ORDER BY valid_from DESC, revision DESC LIMIT 1
                    """, [.text(planID), .date(end)]).first
            }
            return history
        }
    }

    @discardableResult
    public func createPlan(_ content: PlanContent, at date: Date, operationID: String? = nil) throws -> Plan {
        try createPlan(content, id: UUID().uuidString, at: date, operationID: operationID)
    }

    // 作成前の ID を固定して、既存のつながりが新しい計画に戻る場合も検証できるようにする。
    @discardableResult
    func createPlan(_ content: PlanContent, id: String, at date: Date, operationID: String? = nil) throws -> Plan {
        try command("createPlan", operationID: operationID, at: date) {
            try validateLink(from: id, to: content.nextPlanID)
            guard let sort = try db.rows("SELECT coalesce(max(sort), -1) + 1 AS next FROM plan").first?.int("next") else {
                throw HookStoreError("計画の並び順を決められません")
            }
            let plan = Plan(id: id, sort: sort, content: content.normalizingAlarm(), createdAt: date)
            try db.insert(plan)
            try appendRevision(for: plan)
            return plan
        }
    }

    private func validateLink(from id: String, to nextPlanID: String?) throws {
        guard let nextPlanID else { return }
        let chain = try PlanChain(plans: plans())
        if chain.wouldCreateCycle(from: id, to: nextPlanID) {
            throw HookStoreError("この組み合わせは元の計画に戻る")
        }
    }

    private func appendRevision(for plan: Plan) throws {
        let version = PlanRevision(planID: plan.id, revision: plan.revision, validFrom: plan.updatedAt, content: plan.content)
        try db.insert(StoredPlanRevision(version: version, status: plan.status))
    }

    private func revise(_ plan: inout Plan, at date: Date) throws {
        if let previous = try planRevision(planID: plan.id, revision: plan.revision), previous.version.validFrom > date {
            throw HookStoreError("版の開始時刻が前の版より早くなっています")
        }
        guard plan.revision < Int.max else { throw HookStoreError("計画の版番号が上限に達しました") }
        plan.revision += 1
        plan.updatedAt = date
        try db.update(plan, id: plan.id)
        try appendRevision(for: plan)
    }

    @discardableResult
    public func editPlan(id: String, content: PlanContent, expectedRevision: Int? = nil,
                         at date: Date, operationID: String? = nil) throws -> Plan {
        try command("editPlan", operationID: operationID, at: date) {
            var plan = try required(Plan.self, id: id)
            if let expectedRevision, plan.revision != expectedRevision {
                throw HookStoreError("計画が更新されています。読み直してください")
            }
            guard plan.kind == content.kind else { throw HookStoreError("計画の種類は変更できません") }
            try validateLink(from: id, to: content.nextPlanID)
            plan.content = content.normalizingAlarm()
            try revise(&plan, at: date)
            return plan
        }
    }

    @discardableResult
    public func setPlanStatus(id: String, status: PlanStatus, at date: Date, operationID: String? = nil) throws -> Plan {
        try command("setPlanStatus", operationID: operationID, at: date) {
            var plan = try required(Plan.self, id: id)
            if plan.status != status {
                plan.status = status
                try revise(&plan, at: date)
            }
            return plan
        }
    }

    @discardableResult
    public func reorderPlans(_ ids: [String], at date: Date, operationID: String? = nil) throws -> [String] {
        try command("reorderPlans", operationID: operationID, at: date) {
            let all = try plans()
            let selected = Set(ids)
            guard selected.count == ids.count, selected.isSubset(of: Set(all.map(\.id))) else {
                throw HookStoreError("並べ替える計画の ID が不正です")
            }
            // 絞り込んだ一覧の順序を変えるときも、ほかの計画の位置を保つ。
            var replacement = ids.makeIterator()
            let order = all.map { plan in selected.contains(plan.id) ? (replacement.next() ?? plan.id) : plan.id }
            for (sort, id) in order.enumerated() {
                try db.execute("UPDATE plan SET sort = ?, updated_at = ? WHERE id = ? AND sort <> ?",
                               [.int(sort), .date(date), .text(id), .int(sort)])
            }
            return order
        }
    }

    @discardableResult
    public func deletePlan(id: String, at date: Date, operationID: String? = nil) throws -> Bool {
        try command("deletePlan", operationID: operationID, at: date) {
            try db.execute("DELETE FROM plan WHERE id = ?", [.text(id)]) == 1
        }
    }
}
