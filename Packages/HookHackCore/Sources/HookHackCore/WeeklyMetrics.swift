import Foundation

public struct ReplacementCounts: Equatable, Sendable {
    public fileprivate(set) var oldBehavior = 0
    public fileprivate(set) var substitute = 0
    public fileprivate(set) var both = 0
}

public struct UnitAmount: Equatable, Sendable {
    public let unit: String
    public fileprivate(set) var total: Double = 0
    public fileprivate(set) var count = 0
}

public struct WeeklyMetrics: Equatable, Sendable {
    public private(set) var scheduled: Int?
    public var opportunities: Int { started + skipped }
    public private(set) var started = 0
    public private(set) var skipped = 0
    public private(set) var unknown = 0
    public private(set) var amountsByUnit: [String: UnitAmount] = [:]
    public var amountTotal: Double? { amountsByUnit.count == 1 ? amountsByUnit.values.first?.total : nil }
    public var amountCount: Int { amountsByUnit.values.reduce(0) { $0 + $1.count } }
    public private(set) var unpromptedStarts = 0
    public private(set) var returned = 0
    public private(set) var didNotReturn = 0
    public private(set) var pending = 0
    public private(set) var replacement: ReplacementCounts?
    public private(set) var automaticity: [Automaticity: Int] = [:]

    // 翌週以降も渡す。見送りとの組は、その見送りの週に帰属する。
    public static func calculate(for plan: Plan, in week: WeekRange, scheduledDays: [LocalDay],
                                 hadScheduledContent: Bool = false, opportunities: [Opportunity]) -> Self {
        let scheduled = Set(scheduledDays.filter(week.contains))
        var result = Self()
        if hadScheduledContent || !scheduled.isEmpty {
            result.scheduled = scheduled.count
        }
        if plan.kind == .replace { result.replacement = ReplacementCounts() }

        let records = opportunities.filter { $0.planID == plan.id }.sorted {
            ($0.occurredAt, $0.id) < ($1.occurredAt, $1.id)
        }
        var nextConfirmed: Outcome?
        for record in records.reversed() {
            if week.contains(record.localDay) {
                result.count(record, nextConfirmed: nextConfirmed)
            }
            if record.outcome == .started || record.outcome == .skipped {
                nextConfirmed = record.outcome
            }
        }
        return result
    }

    private mutating func count(_ record: Opportunity, nextConfirmed: Outcome?) {
        switch record.outcome {
        case .started:
            started += 1
            if !record.prompted { unpromptedStarts += 1 }
        case .skipped:
            skipped += 1
            if nextConfirmed == .started { returned += 1 }
            else if nextConfirmed == .skipped { didNotReturn += 1 }
            else { pending += 1 }
        case .unknown:
            unknown += 1
        case .none:
            break
        }

        if let amount = record.amount {
            let unit = record.unit ?? ""
            var group = amountsByUnit[unit] ?? UnitAmount(unit: unit)
            group.total += amount
            group.count += 1
            amountsByUnit[unit] = group
        }
        if let automatic = record.automatic {
            automaticity[automatic, default: 0] += 1
        }
        if record.oldBehavior == .yes { replacement?.oldBehavior += 1 }
        if record.substitute == .yes { replacement?.substitute += 1 }
        if record.oldBehavior == .yes && record.substitute == .yes { replacement?.both += 1 }
    }
}

public enum Finding: Equatable, Sendable {
    case fewOpportunities
    case fewStarts
    case difficultyReturning
    case reminderDependent
    case stableStarts
    case none

    public static func evaluate(_ week: WeeklyMetrics, remindersEnabled: Bool) -> Self {
        guard week.opportunities >= 3 else { return .fewOpportunities }
        let startRate = Double(week.started) / Double(week.opportunities)
        if startRate < 0.5 { return .fewStarts }

        let resolved = week.returned + week.didNotReturn
        if week.skipped >= 2, resolved > 0, Double(week.returned) / Double(resolved) < 0.5 {
            return .difficultyReturning
        }
        if remindersEnabled, week.started > 0, Double(week.unpromptedStarts) / Double(week.started) < 0.5 {
            return .reminderDependent
        }
        if startRate >= 0.8 { return .stableStarts }
        return .none
    }
}
