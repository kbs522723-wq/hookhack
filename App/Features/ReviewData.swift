import Foundation
import HookHackCore
import HookHackStore

nonisolated enum ReviewPeriod: String, CaseIterable {
    case current, previous, four
    var title: String {
        switch self { case .current: "今週"; case .previous: "先週"; case .four: "4週" }
    }
}

nonisolated struct ReviewWeek: Sendable {
    let range: WeekRange
    let metrics: WeeklyMetrics
    let scheduled: Int?
    let amounts: [String: Double]
    let reflection: Reflection?
}

nonisolated struct PlanReview: Sendable {
    let plan: Plan
    let weeks: [ReviewWeek]

    func selected(_ period: ReviewPeriod) -> ArraySlice<ReviewWeek> {
        switch period {
        case .current: weeks.suffix(1)
        case .previous: weeks.dropLast().suffix(1)
        case .four: weeks.suffix(4)
        }
    }

    func trend(_ period: ReviewPeriod) -> ArraySlice<ReviewWeek> {
        weeks.dropLast(period == .previous ? 1 : 0).suffix(4)
    }

    static func ranges(endingAt date: Date, calendar: Calendar) throws -> [WeekRange] {
        try (-4...0).map { offset in
            guard let day = calendar.date(byAdding: .day, value: 7 * offset, to: date),
                  let week = WeekRange(containing: day, calendar: calendar) else {
                throw CocoaError(.coderInvalidValue)
            }
            return week
        }
    }
}

extension HookStore {
    func reviews(at date: Date, calendar: Calendar) throws -> [PlanReview] {
        let weeks = try PlanReview.ranges(endingAt: date, calendar: calendar)
        guard let first = weeks.first, let lastDay = LocalDay("9999-12-31") else {
            throw CocoaError(.coderInvalidValue)
        }
        // 見送りの次の確定記録は、表示期間が終わった後にあることもある。
        let rows = try Dictionary(grouping: opportunities(in: first.start...lastDay), by: \.planID)
        return try plans().filter { $0.status != .archived }.map { plan in
            let records = rows[plan.id] ?? []
            var units = [plan.revision: plan.content.unit ?? ""]
            let summaries = try weeks.map { week in
                let history = try revisionsByDay(planID: plan.id, in: week)
                let days = Schedule.days(in: week) { history[$0]?.activeContent }
                let scheduled = history.isEmpty ? plan.content.cue.kind.hasSchedule
                    : history.values.contains { $0.version.content.cue.kind.hasSchedule }
                let metrics = WeeklyMetrics.calculate(for: plan, in: week, scheduledDays: days, opportunities: records)
                var amounts: [String: Double] = [:]
                for record in records where week.contains(record.localDay) {
                    guard let amount = record.amount else { continue }
                    if record.unit == nil, units[record.revision] == nil {
                        units[record.revision] = try planRevision(planID: plan.id, revision: record.revision)?.version.content.unit ?? ""
                    }
                    amounts[record.unit ?? units[record.revision] ?? "", default: 0] += amount
                }
                return try ReviewWeek(range: week, metrics: metrics, scheduled: scheduled ? days.count : nil,
                                      amounts: amounts, reflection: reflection(planID: plan.id, weekStart: week.start))
            }
            return PlanReview(plan: plan, weeks: summaries)
        }
    }
}

extension ArraySlice where Element == ReviewWeek {
    func total(_ key: KeyPath<WeeklyMetrics, Int>) -> Int {
        reduce(0) { $0 + $1.metrics[keyPath: key] }
    }

    func finding(reminders: Bool) -> Finding {
        if count == 1, let week = first { return Finding.evaluate(week.metrics, remindersEnabled: reminders) }
        let opportunities = total(\.opportunities)
        guard opportunities >= 3 else { return .fewOpportunities }
        let starts = total(\.started)
        let rate = Double(starts) / Double(opportunities)
        if rate < 0.5 { return .fewStarts }
        let returned = total(\.returned)
        if total(\.skipped) >= 2, returned < total(\.didNotReturn) { return .difficultyReturning }
        if reminders, total(\.unpromptedStarts) * 2 < starts { return .reminderDependent }
        return rate >= 0.8 ? .stableStarts : .none
    }
}
