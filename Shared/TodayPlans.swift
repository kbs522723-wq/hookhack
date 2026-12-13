import Foundation
import HookHackCore
import HookHackStore

extension TodaySnapshot {
    nonisolated func visiblePlans(calendar: Calendar) -> [Plan] {
        guard let week = WeekRange(containing: day) else { return [] }
        let recorded = Set(opportunities.map(\.planID))
        return activePlans.filter { plan in
            !plan.content.cue.kind.hasSchedule || recorded.contains(plan.id) ||
                Schedule.days(for: plan, in: week, calendar: calendar).contains(day)
        }
    }
}
