import Foundation
import HookHackCore
import HookHackStore

nonisolated struct StoreSnapshot: Sendable {
    let day: LocalDay
    let plans: [Plan]
    let planChain: PlanChain
    let today: [Plan]
    let records: [Opportunity]
    let previous: [String: Opportunity]
    let candidates: [Opportunity]
    let recordVersions: [String: PlanContent]
    let ongoingRuns: [RitualRun]

    func plan(_ id: String) -> Plan? { plans.first { $0.id == id } }

    func latest(for plan: Plan) -> Opportunity? {
        records.filter { $0.planID == plan.id && $0.outcome != .unknown }.max {
            ($0.updatedAt, $0.occurredAt, $0.id) < ($1.updatedAt, $1.occurredAt, $1.id)
        }
    }

    func scheduled(for plan: Plan) -> Opportunity? {
        latest(for: plan) ?? records.first { $0.planID == plan.id && $0.origin == .scheduled }
    }
}

extension HookStore {
    func screenSnapshot(at date: Date, calendar: Calendar) throws -> StoreSnapshot {
        let daily = try today(at: date)
        let includingArchived = try plans()
        let all = includingArchived.filter { $0.status != .archived }
        let visible = daily.visiblePlans(calendar: calendar)
        let previous = try previousRecords(planIDs: visible.map(\.id), before: daily.day)
        let candidates = try pendingSignals(plans: all, today: daily.opportunities)
        let currentRevisions = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0.revision) })
        var versions: [String: PlanContent] = [:]
        for item in daily.opportunities + candidates where currentRevisions[item.planID] != item.revision && versions[item.id] == nil {
            versions[item.id] = try planRevision(planID: item.planID, revision: item.revision)?.version.content
        }
        return StoreSnapshot(day: daily.day, plans: all, planChain: PlanChain(plans: includingArchived),
                             today: visible, records: daily.opportunities,
                             previous: previous, candidates: candidates, recordVersions: versions,
                             ongoingRuns: daily.ongoingRuns)
    }

    private func pendingSignals(plans: [Plan], today: [Opportunity]) throws -> [Opportunity] {
        // 信号が同じ機会にまとまった場合と、前日に届いてまだ確認していない場合を含む。
        let recent = Dictionary(uniqueKeysWithValues: today.map { ($0.id, $0) })
        let planIDs = Set(plans.map(\.id))
        var pending = today.filter { $0.origin == .signal && $0.outcome == .unknown && planIDs.contains($0.planID) }
        var checked = Set(pending.map(\.id))
        for plan in plans {
            for signal in try signals(planID: plan.id) where !signal.isTest {
                guard let id = signal.opportunityID, checked.insert(id).inserted else { continue }
                if let row = try recent[id] ?? opportunity(id: id), row.outcome == .unknown {
                    pending.append(row)
                }
            }
        }
        return pending.sorted { ($0.occurredAt, $0.id) > ($1.occurredAt, $1.id) }
    }

    func weekMetrics(for plan: Plan, day: LocalDay) throws -> WeeklyMetrics {
        guard let week = WeekRange(containing: day) else { throw CocoaError(.coderInvalidValue) }
        let rows = try opportunities(in: week.start...week.end, planID: plan.id)
        return try metrics(for: plan, in: week, records: recordsWithUnits(rows, plan: plan))
    }

    func stepActualTimes(for plan: Plan) throws -> [String: StepActualTime] {
        guard plan.kind == .ritual else { return [:] }
        return StepActualTime.medians(for: plan.content.steps, results: try stepResults(planID: plan.id))
    }

    func seedSample(at date: Date, calendar: Calendar) throws {
        guard let sample = SampleData.make(reference: date, calendar: calendar) else {
            throw CocoaError(.coderInvalidValue)
        }
        var planIDs: [String: String] = [:]
        for plan in sample.plans {
            planIDs[plan.id] = try createPlan(plan.content, at: plan.createdAt).id
        }
        // 保存層が発行した計画 ID にだけ置き換え、見本の時刻・版・回答を保つ。
        for row in sample.opportunities {
            guard let id = planIDs[row.planID] else { throw CocoaError(.coderInvalidValue) }
            let copy = Opportunity(id: row.id, planID: id, revision: row.revision, localDay: row.localDay,
                                   origin: row.origin, occurredAt: row.occurredAt, outcome: row.outcome,
                                   prompted: row.prompted, startedAt: row.startedAt, amount: row.amount,
                                   unit: row.unit, usedMini: row.usedMini, usedFallback: row.usedFallback,
                                   usedEnjoyment: row.usedEnjoyment, oldBehavior: row.oldBehavior,
                                   substitute: row.substitute, reliefTag: row.reliefTag, automatic: row.automatic,
                                   note: row.note, createdAt: row.createdAt, updatedAt: row.updatedAt)
            try saveOpportunity(copy, replacing: nil, at: row.updatedAt)
            if let times = sample.ritualStepSecondsByOpportunity[row.id], let start = row.startedAt {
                let run = try startRitual(planID: id, opportunityID: row.id, at: start,
                                          operationID: "sample-ritual-\(row.id)")
                let finished = times.reduce(run) { current, seconds in
                    current.completingStep(at: current.updatedAt + seconds)
                }
                try saveRitualRun(finished, replacing: run)
            }
        }
    }
}
