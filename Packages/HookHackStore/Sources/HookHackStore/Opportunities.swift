import Foundation
import HookHackCore

public struct ReminderTrialResult: Equatable, Sendable {
    public let before: WeeklyMetrics.StartCounts
    public let during: WeeklyMetrics.StartCounts
}

public struct TodaySnapshot: Sendable {
    public let day: LocalDay
    public let activePlans: [Plan]
    public let opportunities: [Opportunity]
    public let ongoingRuns: [RitualRun]
}

public enum StartDetails: Sendable {
    case entry(amount: Double?, unit: String?, automatic: Automaticity?, oldBehavior: TriState, substitute: TriState, note: String?)
    case replacement(usedSubstitute: Bool, relief: String?)

    fileprivate func apply(to row: inout Opportunity) {
        switch self {
        case let .entry(amount, unit, automatic, oldBehavior, substitute, note):
            row.amount = amount
            if amount != nil { row.unit = unit }
            row.automatic = automatic
            row.oldBehavior = oldBehavior
            row.substitute = substitute
            row.note = note
        case let .replacement(usedSubstitute, relief):
            if usedSubstitute { row.substitute = .yes } else { row.oldBehavior = .no }
            if let relief { row.reliefTag = relief }
        }
    }
}

extension HookStore {
    @discardableResult
    public func receiveSignal(planID: String, source: HookSource, bindingID: String? = nil,
                              at date: Date, isTest: Bool = false, operationID: String) throws -> Signal {
        try activePlanCommand("receiveSignal", planID: planID, operationID: operationID, at: date) { plan in
            let day = try localDay(at: date)
            let binding = try signalBinding(planID: planID, source: source, bindingID: bindingID, isTest: isTest)
            var signal = Signal(id: UUID().uuidString, planID: planID, bindingID: binding, source: source,
                                receivedAt: date, isTest: isTest, operationID: operationID)
            let candidates: [Opportunity]
            if isTest {
                candidates = []
            } else {
                candidates = try db.records(Opportunity.self, """
                    WHERE plan_id = ? AND local_day = ? AND outcome = 'unknown' AND occurred_at <= ?
                    ORDER BY occurred_at DESC, id DESC LIMIT 1
                    """, [.text(planID), .text(day.description), .date(date)])
            }
            switch SignalDecision.resolve(signal, among: candidates, on: day) {
            case .testOnly:
                if let binding {
                    try db.execute("""
                        UPDATE hook_binding SET last_test_at = ? WHERE id = ? AND (last_test_at IS NULL OR last_test_at < ?)
                        """, [.date(date), .text(binding), .date(date)])
                }
                return signal
            case let .merge(opportunityID):
                signal.opportunityID = opportunityID
            case .create:
                let item = Opportunity(id: UUID().uuidString, planID: plan.id, revision: plan.revision,
                                           localDay: day, origin: .signal, occurredAt: date,
                                           unit: plan.content.unit)
                try db.insert(item)
                signal.opportunityID = item.id
            }
            try db.insert(signal)
            return signal
        }
    }

    private func signalBinding(planID: String, source: HookSource, bindingID: String?, isTest: Bool) throws -> String? {
        if let bindingID {
            let entry = try required(HookBinding.self, id: bindingID)
            guard entry.planID == planID, entry.source == source else { throw HookStoreError("信号の接続先が違います") }
            guard isTest || entry.enabled else { throw HookStoreError("この接続は無効です") }
            return entry.id
        }
        let entries = try db.records(HookBinding.self, "WHERE plan_id = ? AND source = ?",
                                     [.text(planID), .text(source.rawValue)])
        guard !entries.isEmpty else { return nil }
        let candidates = isTest ? entries : entries.filter(\.enabled)
        guard !candidates.isEmpty else { throw HookStoreError("この入口の接続は無効です") }
        if isTest && candidates.count > 1 { throw HookStoreError("試験する接続の ID が必要です") }
        return candidates.count == 1 ? candidates[0].id : nil
    }

    public func signals(planID: String) throws -> [Signal] {
        try db.records(Signal.self, "WHERE plan_id = ? ORDER BY received_at DESC, id", [.text(planID)])
    }

    func activePlan(_ id: String) throws -> Plan {
        let plan = try required(Plan.self, id: id)
        guard plan.status == .active else { throw HookStoreError("この計画は有効ではありません") }
        return plan
    }

    @discardableResult
    public func recordStarted(planID: String, at date: Date, prompted: Bool = false, amount: Double? = nil,
                              usedMini: Bool = false, usedFallback: Bool = false, operationID: String) throws -> Opportunity {
        try confirmStart(planID: planID, at: date, prompted: prompted, amount: amount,
                         usedMini: usedMini, usedFallback: usedFallback, operationID: operationID)
    }

    @discardableResult
    public func confirmStart(planID: String, at date: Date, prompted: Bool = false, amount: Double? = nil,
                             usedMini: Bool = false, usedFallback: Bool = false, replacing previous: Opportunity? = nil,
                             operationID: String, details: StartDetails? = nil) throws -> Opportunity {
        // Keep the receipt kind so retries from an earlier version still return the original result.
        try activePlanCommand("recordStarted", planID: planID, operationID: operationID, at: date) { plan in
            if let previous {
                guard previous.planID == planID, try required(Opportunity.self, id: previous.id) == previous else {
                    throw HookStoreError("機会が更新されています。読み直してください")
                }
            }
            return try startOpportunity(plan: plan, at: date, preferred: previous, prompted: prompted,
                                        amount: amount, usedMini: usedMini, usedFallback: usedFallback, details: details)
        }
    }

    func startOpportunity(plan: Plan, at date: Date, preferred: Opportunity? = nil, prompted: Bool,
                          amount: Double? = nil, usedMini: Bool = false, usedFallback: Bool = false,
                          todayOnly: Bool = false, details: StartDetails? = nil) throws -> Opportunity {
        let day = try localDay(at: date)
        let rows = try opportunities(in: day...day, planID: plan.id)
        let scheduled = plan.content.cue.kind.hasSchedule
        var existing: Opportunity?
        if scheduled {
            existing = rows.last { $0.outcome == .started } ?? rows.last { $0.outcome != .unknown }
        } else {
            let recent = try db.records(Opportunity.self, """
                WHERE plan_id = ? AND outcome = 'started' AND coalesce(started_at, occurred_at) BETWEEN ? AND ?
                ORDER BY coalesce(started_at, occurred_at) DESC, id LIMIT 1
                """, [.text(plan.id), .date(date.addingTimeInterval(-10)), .date(date)]).first
            if let recent, !todayOnly || recent.localDay == day {
                if details == nil { return recent }
                existing = recent
            }
        }
        if existing == nil, let preferred, preferred.localDay == day { existing = preferred }
        if existing == nil { existing = rows.last { $0.outcome == .unknown } }
        var row = existing ?? Opportunity(id: UUID().uuidString, planID: plan.id, revision: plan.revision, localDay: day,
                                          origin: scheduled ? .scheduled : (usedFallback ? .fallback : .manual),
                                          occurredAt: date, unit: plan.content.unit)
        let signalled = try existing.map { try receivedPrompt(for: $0) } ?? false
        row.outcome = .started
        row.startedAt = row.startedAt ?? date
        row.amount = amount ?? row.amount
        details?.apply(to: &row)
        row.prompted = existing?.prompted == true || prompted || signalled
        row.usedMini = existing?.usedMini == true || usedMini
        row.usedFallback = existing?.usedFallback == true || usedFallback
        row.updatedAt = date
        if existing == nil { try db.insert(row) }
        else { try db.update(row, id: row.id) }
        return row
    }

    private func receivedPrompt(for item: Opportunity) throws -> Bool {
        guard item.outcome == .unknown else { return false }
        if item.origin == .signal { return true }
        return try !db.rows("SELECT 1 FROM signal WHERE opportunity_id = ? LIMIT 1", [.text(item.id)]).isEmpty
    }

    public func opportunity(id: String) throws -> Opportunity? {
        try db.records(Opportunity.self, "WHERE id = ?", [.text(id)]).first
    }

    @discardableResult
    public func saveOpportunity(_ item: Opportunity, replacing previous: Opportunity?,
                                at date: Date, operationID: String? = nil) throws -> Opportunity {
        try command("saveOpportunity", operationID: operationID, at: date) {
            var edited = item
            edited.updatedAt = date
            if edited.outcome != .unknown,
               previous == nil || previous?.outcome == .unknown || previous?.localDay != edited.localDay,
               try planRevision(planID: edited.planID, revision: edited.revision)?.version.content.cue.kind.hasSchedule == true,
               try !db.rows("""
                   SELECT 1 FROM opportunity WHERE plan_id = ? AND local_day = ? AND id != ? AND outcome != 'unknown' LIMIT 1
                   """, [.text(edited.planID), .text(edited.localDay.description), .text(edited.id)]).isEmpty {
                throw HookStoreError("その日の記録が既にあります。読み直してください")
            }
            if let previous {
                guard edited.id == previous.id, edited.planID == previous.planID else {
                    throw HookStoreError("機会の ID と計画は変更できません")
                }
                let current = try required(Opportunity.self, id: previous.id)
                guard previous == current else { throw HookStoreError("機会が更新されています。読み直してください") }
                if edited.outcome == .started, try receivedPrompt(for: previous) { edited.prompted = true }
                try db.update(edited, id: edited.id)
            } else {
                try db.insert(edited)
            }
            return edited
        }
    }

    @discardableResult
    public func deleteOpportunity(id: String, at date: Date, operationID: String? = nil) throws -> Bool {
        try command("deleteOpportunity", operationID: operationID, at: date) {
            try db.execute("DELETE FROM opportunity WHERE id = ?", [.text(id)]) == 1
        }
    }

    public func reminderTrialResult(for plan: Plan, on today: LocalDay) throws -> ReminderTrialResult? {
        guard let trial = plan.content.reminderTrial, trial.state(on: today) == .awaitingChoice else { return nil }
        guard let start = trial.startedOn.adding(days: -7), let end = trial.startedOn.adding(days: -1) else {
            throw CocoaError(.coderInvalidValue)
        }
        // 操作日は通知の有無が混ざるので、前後の7日を別々に読む。
        return try db.transaction(write: false) {
            let before = try opportunities(in: start...end, planID: plan.id)
            let during = try opportunities(in: trial.firstDay...trial.lastDay, planID: plan.id)
            return ReminderTrialResult(before: WeeklyMetrics.startCounts(before), during: WeeklyMetrics.startCounts(during))
        }
    }

    public func opportunities(in days: ClosedRange<LocalDay>, planID: String? = nil) throws -> [Opportunity] {
        var clause = "WHERE local_day BETWEEN ? AND ?"
        var arguments: [SQLValue] = [.text(days.lowerBound.description), .text(days.upperBound.description)]
        if let planID {
            clause += " AND plan_id = ?"
            arguments.append(.text(planID))
        }
        return try db.records(Opportunity.self, clause + " ORDER BY occurred_at, id", arguments)
    }

    public func previousRecords(planIDs: [String], before day: LocalDay) throws -> [String: Opportunity] {
        guard !planIDs.isEmpty else { return [:] }
        return try db.transaction(write: false) {
            var previous: [String: Opportunity] = [:]
            for planID in planIDs {
                previous[planID] = try db.records(Opportunity.self, """
                    WHERE plan_id = ? AND local_day < ? AND outcome != 'unknown'
                    ORDER BY local_day DESC, occurred_at DESC, id DESC LIMIT 1
                    """, [.text(planID), .text(day.description)]).first
            }
            return previous
        }
    }

    public func today(at date: Date) throws -> TodaySnapshot {
        let day = try localDay(at: date)
        return try db.transaction(write: false) {
            try TodaySnapshot(day: day, activePlans: plans(status: .active), opportunities: opportunities(in: day...day),
                              ongoingRuns: ongoingRuns())
        }
    }
}
