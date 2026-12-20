import Foundation
import HookHackCore
import HookHackStore

nonisolated enum ReviewPeriod: String, CaseIterable {
    case current, previous, four
    var title: String {
        switch self { case .current: "今週"; case .previous: "先週"; case .four: "4週" }
    }
}

nonisolated struct PlanReview: Sendable {
    let plan: Plan
    let weeks: [ReviewWeek]
    let calendar: Calendar
    var trialResult: ReminderTrialResult?

    func selected(_ period: ReviewPeriod) -> ArraySlice<ReviewWeek> {
        switch period {
        case .current: weeks.suffix(1)
        case .previous: weeks.dropLast().suffix(1)
        case .four: weeks.suffix(4)
        }
    }

    func trend(_ period: ReviewPeriod) -> ArraySlice<ReviewWeek> {
        weeks[..<selected(period).endIndex].trend(since: plan.createdAt, calendar: calendar)
    }

    func carryover(_ period: ReviewPeriod) -> (start: LocalDay, note: String)? {
        weeks[..<selected(period).endIndex].carryover
    }

    static func ranges(endingAt date: Date, calendar: Calendar) throws -> [WeekRange] {
        try (-11...0).map { offset in
            guard let day = calendar.date(byAdding: .day, value: 7 * offset, to: date),
                  let week = WeekRange(containing: day, calendar: calendar) else {
                throw CocoaError(.coderInvalidValue)
            }
            return week
        }
    }
}

extension HookStore {
    func recordsWithUnits(_ records: [Opportunity], plan: Plan) throws -> [Opportunity] {
        var units = [plan.revision: plan.content.unit ?? ""]
        return try records.map { record in
            guard record.amount != nil, record.unit == nil else { return record }
            if units[record.revision] == nil {
                units[record.revision] = try planRevision(planID: plan.id, revision: record.revision)?.version.content.unit ?? ""
            }
            var copy = record
            copy.unit = units[record.revision]
            return copy
        }
    }

    func metrics(for plan: Plan, in week: WeekRange, records: [Opportunity],
                 calendar: Calendar = .current) throws -> WeeklyMetrics {
        let history = try revisionsByDay(planID: plan.id, in: week)
        let days = Schedule.days(in: week) { history[$0]?.activeContent }
        let scheduled = history.values.contains { $0.activeContent?.cue.kind.hasSchedule == true }
        var historical = plan
        if let content = week.days.reversed().compactMap({ history[$0]?.version.content }).first {
            historical.content = content
        }
        return WeeklyMetrics.calculate(for: historical, in: week, scheduledDays: days,
                                       hadScheduledContent: scheduled, opportunities: records, calendar: calendar)
    }

    func reviews(at date: Date, calendar: Calendar) throws -> [PlanReview] {
        let weeks = try PlanReview.ranges(endingAt: date, calendar: calendar)
        guard let first = weeks.first, let lastDay = LocalDay("9999-12-31"),
              let today = LocalDay(date, calendar: calendar) else {
            throw CocoaError(.coderInvalidValue)
        }
        // 見送りの次の確定記録は、表示期間が終わった後にあることもある。
        let rows = try Dictionary(grouping: opportunities(in: first.start...lastDay), by: \.planID)
        return try plans().filter { $0.status != .archived }.map { plan in
            let records = try recordsWithUnits(rows[plan.id] ?? [], plan: plan)
            let summaries = try weeks.map { week in
                let metrics = try self.metrics(for: plan, in: week, records: records, calendar: calendar)
                return try ReviewWeek(range: week, metrics: metrics, reflection: reflection(planID: plan.id, weekStart: week.start))
            }
            return try PlanReview(plan: plan, weeks: summaries, calendar: calendar,
                                  trialResult: reminderTrialResult(for: plan, on: today))
        }
    }
}

extension ArraySlice where Element == ReviewWeek {
    func total(_ key: KeyPath<WeeklyMetrics, Int>) -> Int {
        reduce(0) { $0 + $1.metrics[keyPath: key] }
    }

    func replacementBreakdown() -> ReplacementBreakdown {
        reduce(into: ReplacementBreakdown()) { result, week in
            result.merge(week.metrics.replacementBreakdown)
        }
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
