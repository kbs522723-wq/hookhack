import Foundation

public struct ReplacementCounts: Equatable, Sendable {
    public fileprivate(set) var oldBehavior = 0
    public fileprivate(set) var substitute = 0
    public fileprivate(set) var both = 0
    public fileprivate(set) var refrained = 0
    public var total: Int { oldBehavior + substitute + refrained }

    fileprivate mutating func add(_ other: Self) {
        oldBehavior += other.oldBehavior
        substitute += other.substitute
        both += other.both
        refrained += other.refrained
    }
}

public enum TimeBand: CaseIterable, Hashable, Sendable {
    case morning, midday, evening, lateNight

    fileprivate init(hour: Int) {
        switch hour {
        case 5..<11: self = .morning
        case 11..<17: self = .midday
        case 17..<23: self = .evening
        default: self = .lateNight
        }
    }
}

public struct ReplacementBreakdown: Equatable, Sendable {
    public private(set) var recordCount = 0
    public private(set) var byRelief: [String: ReplacementCounts] = [:]
    public private(set) var byBand: [TimeBand: ReplacementCounts] = [:]

    public init() {}

    public var sortedReliefs: [(key: String, value: ReplacementCounts)] {
        byRelief.sorted { lhs, rhs in
            if lhs.key.isEmpty != rhs.key.isEmpty { return rhs.key.isEmpty }
            if lhs.value.total != rhs.value.total { return lhs.value.total > rhs.value.total }
            return lhs.key < rhs.key
        }
    }

    fileprivate mutating func add(_ counts: ReplacementCounts, relief: String, band: TimeBand) {
        // 元の行動と代わりが両方あっても、表示条件では1件と数える。
        recordCount += 1
        byRelief[relief, default: ReplacementCounts()].add(counts)
        byBand[band, default: ReplacementCounts()].add(counts)
    }

    public mutating func merge(_ other: Self) {
        recordCount += other.recordCount
        for (tag, counts) in other.byRelief {
            byRelief[tag, default: ReplacementCounts()].add(counts)
        }
        for (band, counts) in other.byBand {
            byBand[band, default: ReplacementCounts()].add(counts)
        }
    }
}

public struct UnitAmount: Equatable, Sendable {
    public let unit: String
    public fileprivate(set) var total: Double = 0
    public fileprivate(set) var count = 0
}

public struct WeeklyMetrics: Equatable, Sendable {
    public struct StartCounts: Equatable, Sendable {
        public let opportunities: Int
        public let started: Int
    }

    // 週の境界と無関係な期間でも、機会と開始は週の表と同じ判定で数える。
    public static func startCounts(_ records: [Opportunity]) -> StartCounts {
        var metrics = Self()
        for record in records { metrics.countOutcome(record, nextConfirmed: nil) }
        return StartCounts(opportunities: metrics.opportunities, started: metrics.started)
    }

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
    public private(set) var replacementBreakdown = ReplacementBreakdown()
    public private(set) var automaticity: [Automaticity: Int] = [:]

    // 翌週以降も渡す。見送りとの組は、その見送りの週に帰属する。
    public static func calculate(for plan: Plan, in week: WeekRange, scheduledDays: [LocalDay],
                                 hadScheduledContent: Bool = false, opportunities: [Opportunity],
                                 calendar: Calendar = .current) -> Self {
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
                result.count(record, nextConfirmed: nextConfirmed, calendar: calendar)
            }
            if record.outcome == .started || record.outcome == .skipped {
                nextConfirmed = record.outcome
            }
        }
        return result
    }

    private mutating func countOutcome(_ record: Opportunity, nextConfirmed: Outcome?) {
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
    }

    private mutating func count(_ record: Opportunity, nextConfirmed: Outcome?, calendar: Calendar) {
        countOutcome(record, nextConfirmed: nextConfirmed)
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
        guard replacement != nil else { return }
        var counts = ReplacementCounts()
        if record.oldBehavior == .yes { counts.oldBehavior = 1 }
        if record.substitute == .yes { counts.substitute = 1 }
        if record.oldBehavior == .yes && record.substitute == .yes { counts.both = 1 }
        if record.outcome == .started && record.oldBehavior == .no && record.substitute != .yes {
            counts.refrained = 1
        }
        guard counts.total > 0 else { return }
        replacement?.add(counts)
        let band = TimeBand(hour: calendar.component(.hour, from: record.occurredAt))
        replacementBreakdown.add(counts, relief: record.reliefTag ?? "", band: band)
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
