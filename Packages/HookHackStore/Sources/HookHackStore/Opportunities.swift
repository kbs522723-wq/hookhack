import Foundation
import HookHackCore

public struct TodaySnapshot: Sendable {
    public let day: LocalDay
    public let activePlans: [Plan]
    public let opportunities: [Opportunity]
    public let ongoingRuns: [RitualRun]
}

extension HookStore {
    @discardableResult
    public func receiveSignal(planID: String, source: HookSource, bindingID: String? = nil,
                              at date: Date, isTest: Bool = false, operationID: String) throws -> Signal {
        try command("receiveSignal", operationID: operationID, at: date) {
            let plan = try required(Plan.self, id: planID)
            let binding = try signalBinding(planID: planID, source: source, bindingID: bindingID, isTest: isTest)
            var signal = Signal(id: UUID().uuidString, planID: planID, bindingID: binding, source: source,
                                receivedAt: date, isTest: isTest, operationID: operationID)
            let candidates: [Opportunity]
            if isTest {
                candidates = []
            } else {
                candidates = try db.records(Opportunity.self, """
                    WHERE plan_id = ? AND outcome = 'unknown' AND occurred_at <= ?
                    ORDER BY occurred_at DESC, id DESC LIMIT 1
                    """, [.text(planID), .date(date)])
            }
            switch SignalDecision.resolve(signal, among: candidates) {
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
                let item = try Opportunity(id: UUID().uuidString, planID: plan.id, revision: plan.revision,
                                           localDay: localDay(at: date), origin: .signal, occurredAt: date,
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

    @discardableResult
    public func recordStarted(planID: String, at date: Date, prompted: Bool = false, amount: Double? = nil,
                              usedMini: Bool = false, usedFallback: Bool = false, operationID: String) throws -> Opportunity {
        try command("recordStarted", operationID: operationID, at: date) {
            try startOpportunity(plan: required(Plan.self, id: planID), at: date, prompted: prompted,
                                 amount: amount, usedMini: usedMini, usedFallback: usedFallback)
        }
    }

    func startOpportunity(plan: Plan, at date: Date, prompted: Bool, amount: Double? = nil,
                          usedMini: Bool = false, usedFallback: Bool = false) throws -> Opportunity {
        let day = try localDay(at: date)
        let scheduled = plan.content.cue.kind.hasSchedule
        if scheduled, var item = try db.records(Opportunity.self, """
            WHERE plan_id = ? AND local_day = ? AND origin = 'scheduled'
            """, [.text(plan.id), .text(day.description)]).first {
            item.outcome = .started
            item.startedAt = item.startedAt ?? date
            item.prompted = prompted
            item.amount = amount ?? item.amount
            item.usedMini = usedMini
            item.usedFallback = usedFallback
            item.updatedAt = date
            try db.update(item, id: item.id)
            return item
        }
        let item = Opportunity(id: UUID().uuidString, planID: plan.id, revision: plan.revision, localDay: day,
                               origin: scheduled ? .scheduled : (usedFallback ? .fallback : .manual),
                               occurredAt: date, outcome: .started, prompted: prompted, startedAt: date,
                               amount: amount, unit: plan.content.unit, usedMini: usedMini, usedFallback: usedFallback)
        try db.insert(item)
        return item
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
            if let previous {
                let current = try required(Opportunity.self, id: edited.id)
                guard previous == current else { throw HookStoreError("機会が更新されています。読み直してください") }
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

    public func opportunities(in days: ClosedRange<LocalDay>, planID: String? = nil) throws -> [Opportunity] {
        var clause = "WHERE local_day BETWEEN ? AND ?"
        var arguments: [SQLValue] = [.text(days.lowerBound.description), .text(days.upperBound.description)]
        if let planID {
            clause += " AND plan_id = ?"
            arguments.append(.text(planID))
        }
        return try db.records(Opportunity.self, clause + " ORDER BY occurred_at, id", arguments)
    }

    public func today(at date: Date) throws -> TodaySnapshot {
        let day = try localDay(at: date)
        return try db.transaction(write: false) {
            try TodaySnapshot(day: day, activePlans: plans(status: .active), opportunities: opportunities(in: day...day),
                              ongoingRuns: ongoingRuns())
        }
    }
}
