import Foundation

public struct PlanChain: Sendable {
    private let links: [String: String]

    /// 保管中の計画も、再開したときに輪にならないように含める。
    public init(plans: [Plan]) {
        var links: [String: String] = [:]
        for plan in plans { links[plan.id] = plan.content.nextPlanID }
        self.links = links
    }

    public func wouldCreateCycle(from sourceID: String, to targetID: String) -> Bool {
        var visited = Set<String>()
        var next: String? = targetID
        while let id = next, visited.insert(id).inserted {
            if id == sourceID { return true }
            next = links[id]
        }
        return false
    }

    public struct Suggestion: Equatable, Sendable {
        public let source: Plan
        public let target: Plan
    }

    /// 当日の開始記録から、現在の計画の1段先だけを見る。候補は機会にしない。
    /// 前日以前に届いて未確認のままの機会は当日の記録に入らないので、`pendingPlanIDs` で別に受け取る。
    public static func suggestions(on day: LocalDay, plans: [Plan], opportunities: [Opportunity],
                                   runs: [RitualRun], hiddenPlanIDs: Set<String>,
                                   pendingPlanIDs: Set<String> = []) -> [Suggestion] {
        guard plans.contains(where: { $0.content.nextPlanID != nil }) else { return [] }
        let active = Dictionary(uniqueKeysWithValues: plans.filter { $0.status == .active }.map { ($0.id, $0) })
        let ongoing = Set(runs.filter { $0.state == .running || $0.state == .paused }.map(\.planID))
        let today = opportunities.filter { $0.localDay == day }
        var excluded = Set(today.map(\.planID)).union(hiddenPlanIDs).union(pendingPlanIDs)
        let starts = today.filter { $0.outcome == .started }.sorted {
            ($0.startedAt ?? $0.occurredAt, $0.planID) < ($1.startedAt ?? $1.occurredAt, $1.planID)
        }
        return starts.compactMap { row in
            guard let source = active[row.planID], !ongoing.contains(source.id),
                  let id = source.content.nextPlanID, let target = active[id],
                  !ongoing.contains(id), excluded.insert(id).inserted else { return nil }
            return Suggestion(source: source, target: target)
        }
    }
}
